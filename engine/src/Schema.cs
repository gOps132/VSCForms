using System.Text.Json;
using System.Text.Json.Serialization;

namespace VSCForms.Engine;

/// <summary>Data transfer objects for the Form Schema. See SCHEMA.md — this file implements it.</summary>
public sealed class FormSchema
{
    [JsonPropertyName("schemaVersion")] public int SchemaVersion { get; set; } = 1;
    [JsonPropertyName("form")] public required FormInfo Form { get; set; }
    [JsonPropertyName("controls")] public required List<ControlNode> Controls { get; set; }
    [JsonPropertyName("analysis")] public required Analysis Analysis { get; set; }
}

public sealed class FormInfo
{
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("text")] public string Text { get; set; } = "";
    [JsonPropertyName("clientSize")] public required SizeDto ClientSize { get; set; }
    [JsonPropertyName("className")] public string ClassName { get; set; } = "";
    [JsonPropertyName("backColor")] public string? BackColor { get; set; }
    [JsonPropertyName("events")] public Dictionary<string, string>? Events { get; set; }
}

public sealed class SizeDto
{
    [JsonPropertyName("width")] public int Width { get; set; }
    [JsonPropertyName("height")] public int Height { get; set; }
}

public sealed class PointDto
{
    [JsonPropertyName("x")] public int X { get; set; }
    [JsonPropertyName("y")] public int Y { get; set; }
}

public sealed class ControlNode
{
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("type")] public string Type { get; set; } = "";
    [JsonPropertyName("children")] public List<ControlNode> Children { get; set; } = new();
    [JsonPropertyName("properties")] public required ControlProperties Properties { get; set; } = new();
    [JsonPropertyName("locked")] public bool Locked { get; set; }
    [JsonPropertyName("lockedReason")] public string? LockedReason { get; set; }
    [JsonPropertyName("events")] public Dictionary<string, string>? Events { get; set; }
}

public sealed class ControlProperties
{
    // geometry — always present, always modelled
    [JsonPropertyName("x")] public int X { get; set; }
    [JsonPropertyName("y")] public int Y { get; set; }
    [JsonPropertyName("width")] public int Width { get; set; }
    [JsonPropertyName("height")] public int Height { get; set; }

    // appearance — present only for un-locked controls
    [JsonPropertyName("text")] public string? Text { get; set; }
    [JsonPropertyName("tabIndex")] public int? TabIndex { get; set; }
    [JsonPropertyName("tabStop")] public bool? TabStop { get; set; }
    [JsonPropertyName("backColor")] public string? BackColor { get; set; }
    [JsonPropertyName("foreColor")] public string? ForeColor { get; set; }
    [JsonPropertyName("visible")] public bool? Visible { get; set; }
    [JsonPropertyName("enabled")] public bool? Enabled { get; set; }
    [JsonPropertyName("font")] public FontDto? Font { get; set; }
    [JsonPropertyName("items")] public string[]? Items { get; set; }
    [JsonPropertyName("selectedIndex")] public int? SelectedIndex { get; set; }
    [JsonPropertyName("selectedItem")] public string? SelectedItem { get; set; }
    [JsonPropertyName("dropDownStyle")] public string? DropDownStyle { get; set; }
    [JsonPropertyName("multiline")] public bool? Multiline { get; set; }
    [JsonPropertyName("readOnly")] public bool? ReadOnly { get; set; }
    [JsonPropertyName("maxLength")] public int? MaxLength { get; set; }
    [JsonPropertyName("passwordChar")] public string? PasswordChar { get; set; }
    [JsonPropertyName("scrollBars")] public string? ScrollBars { get; set; }
    [JsonPropertyName("minimum")] public decimal? Minimum { get; set; }
    [JsonPropertyName("maximum")] public decimal? Maximum { get; set; }
    [JsonPropertyName("value")]
    [JsonConverter(typeof(FlexibleValueConverter))]
    public object? Value { get; set; }

    [JsonIgnore]
    public decimal? NumericValue => Value switch
    {
        decimal d => d,
        long l => l,
        int i => i,
        double db => (decimal)db,
        float f => (decimal)f,
        string s when decimal.TryParse(s, System.Globalization.NumberStyles.Any, System.Globalization.CultureInfo.InvariantCulture, out var parsed) => parsed,
        JsonElement je when je.ValueKind == JsonValueKind.Number && je.TryGetDecimal(out var jd) => jd,
        _ => null,
    };

    [JsonIgnore]
    public string? StringValue => Value switch
    {
        string s => s,
        JsonElement je when je.ValueKind == JsonValueKind.String => je.GetString(),
        _ => Value?.ToString(),
    };

    [JsonPropertyName("format")] public string? Format { get; set; }
    [JsonPropertyName("customFormat")] public string? CustomFormat { get; set; }
    [JsonPropertyName("minDate")] public string? MinDate { get; set; }
    [JsonPropertyName("maxDate")] public string? MaxDate { get; set; }
    [JsonPropertyName("checked")] public bool? Checked { get; set; }
    [JsonPropertyName("textAlign")] public string? TextAlign { get; set; }
    [JsonPropertyName("borderStyle")] public string? BorderStyle { get; set; }
    [JsonPropertyName("autoSize")] public bool? AutoSize { get; set; }
}

public sealed class FontDto
{
    [JsonPropertyName("size")] public float Size { get; set; }
    [JsonPropertyName("bold")] public bool Bold { get; set; }
    [JsonPropertyName("italic")] public bool Italic { get; set; }
    [JsonPropertyName("family")] public string? Family { get; set; }
}

public sealed class Analysis
{
    [JsonPropertyName("modelledCount")] public int ModelledCount { get; set; }
    [JsonPropertyName("unmodelledCount")] public int UnmodelledCount { get; set; }
    [JsonPropertyName("coveragePercent")] public double CoveragePercent { get; set; }
    [JsonPropertyName("refuses")] public List<string> Refuses { get; set; } = new();
    [JsonPropertyName("warnings")] public List<string> Warnings { get; set; } = new();
}

/// <summary>One engine request/response envelope over stdio. Newline-delimited JSON.</summary>
public sealed class Request
{
    [JsonPropertyName("id")] public int Id { get; set; }
    [JsonPropertyName("cmd")] public string Cmd { get; set; } = "";
    [JsonPropertyName("path")] public string? Path { get; set; }
    [JsonPropertyName("schema")] public FormSchema? Schema { get; set; }

    [JsonPropertyName("workspaceRoot")] public string? WorkspaceRoot { get; set; } // detect

    // `new` only. `name` is a C# identifier; `parent` is an existing or creatable directory.
    [JsonPropertyName("name")] public string? Name { get; set; }
    [JsonPropertyName("parent")] public string? Parent { get; set; }
    [JsonPropertyName("template")] public string? Template { get; set; }
    [JsonPropertyName("language")] public string? Language { get; set; }

    // `rename` only. See docs/adr/0008-rename-boundary.md.
    [JsonPropertyName("from")] public string? From { get; set; }
    [JsonPropertyName("to")] public string? To { get; set; }

    // `wireEvent` and `unwireEvent` only. See docs/adr/0011-event-scaffolding-boundary.md.
    [JsonPropertyName("controlId")] public string? ControlId { get; set; }
    [JsonPropertyName("eventName")] public string? EventName { get; set; }
    [JsonPropertyName("handlerName")] public string? HandlerName { get; set; }
}

public sealed class Response
{
    [JsonPropertyName("id")] public int Id { get; set; }
    [JsonPropertyName("ok")] public bool Ok { get; set; }
    [JsonPropertyName("schema")] public FormSchema? Schema { get; set; }
    [JsonPropertyName("error")] public string? Error { get; set; }
    [JsonPropertyName("errorKind")] public string? ErrorKind { get; set; }
    [JsonPropertyName("changed")] public bool? Changed { get; set; }

    // `new` and `detect`. `designer` is "" when no Designer file was found.
    [JsonPropertyName("projectDir")] public string? ProjectDir { get; set; }
    [JsonPropertyName("solution")] public string? Solution { get; set; }
    [JsonPropertyName("designer")] public string? Designer { get; set; }
    [JsonPropertyName("windowsTargetingAdded")] public bool? WindowsTargetingAdded { get; set; }

    // `rename` only.
    [JsonPropertyName("codeBehind")] public string? CodeBehind { get; set; }
    [JsonPropertyName("referenceCount")] public int? ReferenceCount { get; set; }

    // `wireEvent` only.
    [JsonPropertyName("targetLine")] public int? TargetLine { get; set; }
    [JsonPropertyName("targetColumn")] public int? TargetColumn { get; set; }
    [JsonPropertyName("createdMethod")] public bool? CreatedMethod { get; set; }
}

public sealed class FlexibleValueConverter : JsonConverter<object?>
{
    public override object? Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
    {
        switch (reader.TokenType)
        {
            case JsonTokenType.Null:
                return null;
            case JsonTokenType.Number:
                if (reader.TryGetDecimal(out var d))
                    return d;
                return reader.GetDouble();
            case JsonTokenType.String:
                return reader.GetString();
            case JsonTokenType.True:
                return true;
            case JsonTokenType.False:
                return false;
            default:
                using (var doc = JsonDocument.ParseValue(ref reader))
                {
                    return doc.RootElement.Clone();
                }
        }
    }

    public override void Write(Utf8JsonWriter writer, object? value, JsonSerializerOptions options)
    {
        switch (value)
        {
            case null:
                writer.WriteNullValue();
                break;
            case int i:
                writer.WriteNumberValue(i);
                break;
            case long l:
                writer.WriteNumberValue(l);
                break;
            case decimal d:
                writer.WriteNumberValue(d);
                break;
            case double db:
                writer.WriteNumberValue(db);
                break;
            case float f:
                writer.WriteNumberValue(f);
                break;
            case string s:
                writer.WriteStringValue(s);
                break;
            case bool b:
                writer.WriteBooleanValue(b);
                break;
            case JsonElement je:
                je.WriteTo(writer);
                break;
            default:
                writer.WriteStringValue(value.ToString());
                break;
        }
    }
}

public static class Json
{
    public static readonly JsonSerializerOptions Options = new()
    {
        PropertyNamingPolicy = null, // attributes are explicit
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
        WriteIndented = false,
    };

    public static string Serialize<T>(T value) => JsonSerializer.Serialize(value, Options);
    public static T? Deserialize<T>(string json) => JsonSerializer.Deserialize<T>(json, Options);
}