// Drive the registered command and real engine, replacing only the VS Code API.
'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const Module = require('node:module');
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), 'forms-'));
const file = fsPath => ({ scheme: 'file', fsPath });
const roots = ['sdk', 'legacy', 'negative', 'boundary'].map(name => path.join(tmp, name));
const commands = new Map();
const opened = [];
const vscode = {
    Uri: { file }, EventEmitter: class {},
    workspace: {
        getConfiguration: () => ({ get: () => path.resolve(__dirname, '../engine/bin/Debug/net10.0',
            process.platform === 'win32' ? 'vscforms-engine.exe' : 'vscforms-engine') }),
        getWorkspaceFolder(uri) {
            const root = roots.find(r => uri.fsPath.startsWith(r + path.sep));
            return root && { uri: file(root) };
        },
    },
    window: {
        registerCustomEditorProvider() {}, showWarningMessage() {},
        createOutputChannel: () => ({ appendLine() {}, dispose() {} }),
    },
    commands: {
        registerCommand: (name, fn) => commands.set(name, fn),
        executeCommand: (...args) => opened.push(args),
    },
};
const load = Module._load;
Module._load = function (name, ...args) {
    return name === 'vscode' ? vscode : load.call(this, name, ...args);
};
const extension = require('../extension/out/extension');
Module._load = load;

function write(name, body) {
    const dest = path.join(tmp, name);
    fs.mkdirSync(path.dirname(dest), { recursive: true });
    fs.writeFileSync(dest, '\ufeff' + body + '\r\n');
}
const sdk = '<Project Sdk="Microsoft.NET.Sdk"><PropertyGroup><UseWindowsForms>True</UseWindowsForms></PropertyGroup></Project>';
const code = 'namespace Demo.Views; public partial class Dialog : Form { public Dialog() { InitializeComponent(); } }';
const designer = 'namespace Demo { namespace Views { partial class Dialog { private void InitializeComponent() {} } } }';
function pair(dir, source = code, generated = designer) {
    write(`${dir}/Dialog.cs`, source);
    write(`${dir}/Dialog.Designer.cs`, generated);
}
function snapshot(dir) {
    return fs.readdirSync(dir).map(name => {
        const p = path.join(dir, name);
        const stat = fs.lstatSync(p);
        return [name, stat.mtimeMs, stat.isDirectory() ? snapshot(p) : stat.isSymbolicLink() ? fs.readlinkSync(p) : fs.readFileSync(p)];
    });
}

async function main() {
    write('outside.csproj', sdk);
    write('sdk/App.csproj', sdk);
    pair('sdk/Views');
    pair('sdk/Shadowed', 'class Form {} namespace Demo.Views { partial class Dialog : Form {} }');
    pair('sdk/Alias', 'using Form = Custom.Widget; ' + code);
    pair('sdk/Removed');
    pair('sdk/DotRemove/Views');
    write('sdk/DotRemove/App.csproj', sdk.replace('</Project>', '<ItemGroup><Compile Remove=".\\Views\\Dialog.Designer.cs" /></ItemGroup></Project>'));
    pair('legacy/ExplicitExclude');
    write('legacy/ExplicitExclude/App.csproj', `<Project><ItemGroup>
        <Reference Include="System.Windows.Forms" />
        <Compile Include="Dialog.cs" />
        <Compile Include="Dialog.Designer.cs" Exclude="./Dialog.Designer.cs" />
    </ItemGroup></Project>`);
    write('sdk/Removed/App.csproj', sdk.replace('</Project>', '<ItemGroup><Compile Remove="*.Designer.cs" /></ItemGroup></Project>'));
    pair('sdk/BadParent');
    write('sdk/BadParent/App.csproj', sdk.replace('</Project>', '<ItemGroup><Compile Update="Dialog.Designer.cs"><DependentUpon>Other.cs</DependentUpon></Compile></ItemGroup></Project>'));
    pair('sdk/Conditional');
    write('sdk/Conditional/App.csproj', sdk.replace('<PropertyGroup>', '<PropertyGroup Condition="false">'));
    pair('sdk/Malformed');
    write('sdk/Malformed/App.csproj', sdk.slice(0, -3));
    pair('sdk/obj');
    if (process.platform !== 'win32') fs.symlinkSync(path.join(tmp, 'loose'), path.join(tmp, 'sdk/Linked'));
    write('legacy/App.csproj', `<Project xmlns="http://schemas.microsoft.com/developer/msbuild/2003"><ItemGroup>
        <Reference Include="System.Windows.Forms, Version=4.0.0.0" />
        <Compile Include="Views\\Dialog.cs"><SubType>Form</SubType></Compile>
        <Compile Include="Views\\Dialog.Designer.cs"><DependentUpon>Dialog.cs</DependentUpon></Compile>
    </ItemGroup></Project>`);
    pair('legacy/Views', code.replace(': Form', ': global::System.Windows.Forms.Form'));
    pair('legacy/Excluded');
    pair('boundary');
    pair('loose');
    write('Standalone.Designer.cs', designer);
    write('Refused.Designer.cs', 'partial class Refused { void InitializeComponent() { this.Dock = DockStyle.Fill; } }');
    write('sdk/Properties/Resources.Designer.cs', 'internal class Resources {}');
    write('sdk/Properties/Settings.Designer.cs', 'partial class Settings : ApplicationSettingsBase {}');
    write('sdk/Missing.cs', code);
    pair('sdk/WrongType', code.replace(': Form', ': Foo.Form'));
    pair('sdk/WrongName', code, designer.replace('Dialog', 'Other'));
    pair('sdk/WrongNamespace', code, designer.replace('Demo', 'Other'));
    pair('sdk/Comment', code, designer.replace('private void InitializeComponent() {}', '/* void InitializeComponent() {} */'));
    pair('sdk/String', 'class Other { string text = "' + code + '"; }');
    pair('sdk/Ambiguous', code, designer + ' class Extra { void InitializeComponent() {} }');
    pair('sdk/Nested');
    write('sdk/Nested/Inner.csproj', sdk.replace('True', 'false'));
    pair('sdk/Many');
    write('sdk/Many/A.csproj', sdk);
    write('sdk/Many/B.csproj', sdk);
    pair('negative');
    write('negative/App.csproj', `<Project Sdk="Microsoft.NET.Sdk.WindowsDesktop"><!-- ${sdk} -->
        <PropertyGroup><OutputType>WinExe</OutputType><TargetFramework>net10.0-windows</TargetFramework></PropertyGroup></Project>`);
    const before = snapshot(tmp);
    extension.activate({ subscriptions: [], extensionPath: path.resolve(__dirname, '../extension') });
    const open = commands.get('vscforms.openInDesigner');
    const uri = name => file(path.join(tmp, name));
    vscode.window.activeTextEditor = { document: { uri: uri('sdk/Views/Dialog.cs') } };
    let count = 0;
    async function check(input, target) {
        await open(typeof input === 'string' ? uri(input) : input);
        assert.deepEqual(opened.splice(0), target ? [['vscode.openWith', uri(target), 'vscforms.formDesigner']] : [], String(input));
        count++;
    }
    await check(undefined, 'sdk/Views/Dialog.Designer.cs');
    await check('legacy/Views/Dialog.cs', 'legacy/Views/Dialog.Designer.cs');
    await check('sdk/DotRemove/Views/Dialog.cs');
    await check('legacy/ExplicitExclude/Dialog.cs');
    await check('Standalone.Designer.cs', 'Standalone.Designer.cs');
    await check('Refused.Designer.cs', 'Refused.Designer.cs');
    if (process.platform !== 'win32') await check('sdk/Linked/Dialog.cs');
    for (const dir of ['legacy/Excluded', 'boundary', 'loose', 'negative', 'sdk/WrongType', 'sdk/WrongName',
        'sdk/Shadowed', 'sdk/Alias', 'sdk/Removed', 'sdk/BadParent', 'sdk/Conditional', 'sdk/Malformed', 'sdk/obj',
        'sdk/WrongNamespace', 'sdk/Comment', 'sdk/String', 'sdk/Ambiguous', 'sdk/Nested', 'sdk/Many']) {
        await check(`${dir}/Dialog.cs`);
    }
    await check('sdk/Properties/Resources.Designer.cs');
    await check('sdk/Properties/Settings.Designer.cs');
    await check('sdk/Missing.cs');
    await check({ scheme: 'untitled', fsPath: uri('sdk/Views/Dialog.cs').fsPath });
    vscode.window.activeTextEditor = undefined;
    await check(undefined);
    assert.deepEqual(snapshot(tmp), before);
    assert.deepEqual(require('../extension/package.json').contributes.customEditors[0].selector, [{ filenamePattern: '*.Designer.cs' }]);
    console.log(`PASS: ${count} designer command cases; fixture bytes, mtimes and text association preserved`);
}
main().finally(() => {
    extension.deactivate();
    fs.rmSync(tmp, { recursive: true, force: true });
}).catch(error => { console.error(error); process.exitCode = 1; });
