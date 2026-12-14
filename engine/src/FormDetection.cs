using System.Xml;
using System.Xml.Linq;
using Microsoft.CodeAnalysis;
using Microsoft.CodeAnalysis.CSharp;
using Microsoft.CodeAnalysis.CSharp.Syntax;

namespace VSCForms.Engine;

/// Read-only discovery for code-behind. Never evaluate a project or load an assembly.
internal static class FormDetection
{
    private const StringComparison IgnoreCase = StringComparison.OrdinalIgnoreCase;

    public static string? Resolve(string path, string? workspaceRoot)
    {
        if (workspaceRoot is null || !Path.IsPathFullyQualified(workspaceRoot) ||
            !Path.IsPathFullyQualified(path) || !path.EndsWith(".cs", IgnoreCase)) return null;
        try
        {
            path = Path.GetFullPath(path);
            var root = Path.GetFullPath(workspaceRoot);
            var relative = Path.GetRelativePath(root, path);
            if (Path.IsPathRooted(relative)) return null;
            var parts = relative.Split(Path.DirectorySeparatorChar);
            var dir = root;
            // Check each component before looking through it, including directories below the project.
            foreach (var part in parts.SkipLast(1))
            {
                if (part is ".." or ".git" || part.Equals("obj", IgnoreCase) || part.Equals("bin", IgnoreCase))
                    return null;
                dir = Path.Combine(dir, part);
                if (IsLink(dir)) return null;
            }
            var designer = Path.ChangeExtension(path, ".Designer.cs");
            if (!File.Exists(designer) || IsLink(designer) || IsLink(path)) return null;
            var project = NearestProject(dir, parts.Length);
            return project != null && IncludesPair(project, path, designer) && Matches(path, designer)
                ? designer : null;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or XmlException)
        {
            return null;
        }
    }

    private static bool IsLink(string path) => File.GetAttributes(path).HasFlag(FileAttributes.ReparsePoint);

    private static string? NearestProject(string dir, int levels)
    {
        while (levels-- > 0)
        {
            var files = Directory.GetFileSystemEntries(dir);
            var projects = files.Where(f => f.EndsWith(".csproj", IgnoreCase)).ToArray();
            if (projects.Length != 0)
                return projects.Length == 1 && !IsLink(projects[0]) ? projects[0] : null;
            if (files.Any(f => Path.GetFileName(f) == ".git" || f.EndsWith(".sln", IgnoreCase)
                || f.EndsWith(".slnx", IgnoreCase))) return null;
            dir = Path.GetDirectoryName(dir)!;
        }
        return null;
    }

    private static CompilationUnitSyntax Parse(string path)
    {
        using var stream = File.OpenRead(path);
        return CSharpSyntaxTree.ParseText(Microsoft.CodeAnalysis.Text.SourceText.From(stream)).GetCompilationUnitRoot();
    }

    private static bool Matches(string path, string designer)
    {
        var generated = Parse(designer);
        var source = Parse(path);
        if (generated.ContainsDiagnostics || source.ContainsDiagnostics) return false;
        // DesignerDocument takes the first InitializeComponent. Reject ambiguous owners.
        var methods = generated.DescendantNodes().OfType<MethodDeclarationSyntax>()
            .Where(m => m.Identifier.Text == "InitializeComponent").ToArray();
        if (methods.Length != 1) return false;
        var init = methods[0];
        if (init.Parent is not ClassDeclarationSyntax owner || !IsPartialClass(owner) ||
            init.Body is null || init.ParameterList.Parameters.Count != 0 || init.TypeParameterList != null ||
            init.Modifiers.Any(SyntaxKind.StaticKeyword) || !init.ReturnType.GetFirstToken().IsKind(SyntaxKind.VoidKeyword))
            return false;

        var matches = source.DescendantNodes().OfType<ClassDeclarationSyntax>()
            .Where(c => c.Identifier.ValueText == owner.Identifier.ValueText && Namespace(c) == Namespace(owner))
            .ToArray();
        if (matches.Length != 1 || !IsPartialClass(matches[0])) return false;
        var baseType = matches[0].BaseList?.Types.FirstOrDefault()?.Type.ToString();
        if (baseType == "Form" && source.DescendantNodes().Any(n => n is
            UsingDirectiveSyntax { Alias.Name.Identifier.ValueText: "Form" } or
            BaseTypeDeclarationSyntax { Identifier.ValueText: "Form" })) return false;
        return baseType is "Form" or "System.Windows.Forms.Form" or "global::System.Windows.Forms.Form";
    }

    private static bool IsPartialClass(ClassDeclarationSyntax c) =>
        c.Modifiers.Any(SyntaxKind.PartialKeyword) && c.TypeParameterList is null &&
        c.Parent is CompilationUnitSyntax or BaseNamespaceDeclarationSyntax;

    private static string Namespace(ClassDeclarationSyntax c) => string.Join('.', c.Ancestors()
        .OfType<BaseNamespaceDeclarationSyntax>().Reverse().Select(n => n.Name.ToString()));

    private static bool IncludesPair(string project, string code, string designer)
    {
        using var stream = File.OpenRead(project);
        using var reader = XmlReader.Create(stream, new XmlReaderSettings { DtdProcessing = DtdProcessing.Prohibit });
        var xml = XElement.Load(reader);
        if (xml.Name.LocalName != "Project") return false;
        var ns = xml.Name.Namespace;
        var properties = xml.Elements(ns + "PropertyGroup").Elements().ToArray();
        var items = xml.Elements(ns + "ItemGroup").Elements().ToArray();
        bool Unconditional(XElement e) => e.Attribute("Condition") is null && e.Parent?.Attribute("Condition") is null;
        bool Enabled(string name, bool fallback = false)
        {
            var values = properties.Where(e => e.Name == ns + name).ToArray();
            return values.Length == 0 ? fallback : values.All(e => Unconditional(e) && e.Value.Trim().Equals("true", IgnoreCase));
        }

        var sdk = xml.Attribute("Sdk") is not null || xml.Element(ns + "Sdk") is not null;
        var formsReference = items.Any(i => i.Name == ns + "Reference" && Unconditional(i)
            && i.Attribute("Include")?.Value.Split(',')[0].Trim().Equals("System.Windows.Forms", IgnoreCase) == true);
        if (sdk ? !Enabled("UseWindowsForms") : !formsReference) return false;

        var implicitCompile = sdk && Enabled("EnableDefaultItems", true) && Enabled("EnableDefaultCompileItems", true);
        var compile = items.Where(i => i.Name == ns + "Compile").ToArray();
        bool Included(string path)
        {
            bool IsPattern(string value) => value.IndexOfAny(['*', '?', ';', '$', '@', '%']) >= 0;
            bool NamesFile(XAttribute? attr)
            {
                if (attr is null || IsPattern(attr.Value)) return false;
                var literal = attr.Value.Trim().Replace('\\', '/');
                return literal.Length > 0 && Path.GetFullPath(literal, Path.GetDirectoryName(project)!)
                    .Equals(path, IgnoreCase);
            }
            // Do not expand MSBuild expressions or assume a wildcard exclusion is harmless.
            foreach (var removal in compile.Attributes("Remove"))
            {
                if (IsPattern(removal.Value) || NamesFile(removal))
                    return false;
            }
            var entries = compile.Where(i => NamesFile(i.Attribute("Include")) || NamesFile(i.Attribute("Update"))).ToArray();
            if (entries.Length == 0) return implicitCompile;
            if (entries.Length != 1 || !Unconditional(entries[0]) ||
                (!implicitCompile && entries[0].Attribute("Include") is null)) return false;
            var exclude = entries[0].Attribute("Exclude");
            if (exclude != null && (IsPattern(exclude.Value) || NamesFile(exclude))) return false;
            var parent = entries[0].Element(ns + "DependentUpon")?.Value.Trim();
            return parent is null || (path == designer && parent.Equals(Path.GetFileName(code), IgnoreCase));
        }
        return Included(code) && Included(designer);
    }
}
