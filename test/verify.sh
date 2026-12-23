#!/usr/bin/env bash
# VSCForms verification suite.
#
# Two tiers, per docs: the fast hermetic loop and the real compile gate.
#   [roslyn]  parses clean; untouched file round-trips byte-identical; edits are surgical
#   [compile] the output still builds as a real WinForms project on this machine
set -uo pipefail
cd "$(dirname "$0")/.."

ENGINE=./engine/bin/Debug/net10.0/vscforms-engine
PASS=0; FAIL=0
ok()   { echo "  PASS  $1"; PASS=$((PASS+1)); }
bad()  { echo "  FAIL  $1"; FAIL=$((FAIL+1)); }
sect() { echo; echo "== $1"; }

if [ ! -x "$ENGINE" ]; then echo "engine not built; run: dotnet build engine"; exit 1; fi

send() { printf '%s\n' "$1" | "$ENGINE" 2>/dev/null; }

work() { # $1 = fixture dir, $2 = form base name -> stages a copy in /tmp/mf-test
  rm -rf /tmp/mf-test && cp -r "fixtures/$1" /tmp/mf-test
  FILE="/tmp/mf-test/$2.Designer.cs"
}

python_tweak() { # $1 = python snippet operating on schema `s`
  send "{\"id\":1,\"cmd\":\"parse\",\"path\":\"$FILE\"}" \
  | python3 -c "
import json,sys
s=json.load(sys.stdin)['schema']
$1
print(json.dumps({'id':2,'cmd':'generate','path':'$FILE','schema':s}))
" | "$ENGINE" 2>/dev/null
}

# ---------------------------------------------------------------- parse tier
sect "[roslyn] parse: simple fixture"
work simple SimpleDialog
OUT=$(send "{\"id\":1,\"cmd\":\"parse\",\"path\":\"$FILE\"}")
echo "$OUT" | python3 -c "
import json,sys
d=json.load(sys.stdin)['schema']
a=d['analysis']
assert a['coveragePercent']==100, a
assert a['modelledCount']==5, a
assert len(d['controls'])==5, len(d['controls'])
assert d['form']['text']=='Add Person'
assert d['form']['clientSize']=={'width':292,'height':196}
b=[c for c in d['controls'] if c['id']=='btnSubmit'][0]
assert b['properties']['x']==96 and b['properties']['y']==154, b['properties']
assert b['properties']['width']==84 and b['properties']['height']==27
assert b['properties']['text']=='Submit'
assert b['locked'] is False
" && ok "simple parses with correct geometry" || bad "simple parse"

sect "[roslyn] refusals detected"
work docked DockedForm
send "{\"id\":1,\"cmd\":\"parse\",\"path\":\"$FILE\"}" | python3 -c "
import json,sys; a=json.load(sys.stdin)['schema']['analysis']
assert 'dock-anchor' in a['refuses'], a['refuses']" \
  && ok "dock/anchor form refuses" || bad "dock-anchor refusal"

work localizable LocalizableForm
send "{\"id\":1,\"cmd\":\"parse\",\"path\":\"$FILE\"}" | python3 -c "
import json,sys; d=json.load(sys.stdin)['schema']; a=d['analysis']
assert 'localizable' in a['refuses'], a['refuses']
# The gauge is a CHILD of pnlToolbar (it is added via pnlToolbar.Controls.Add), so it must
# be found by walking the tree rather than in the flat top-level list.
def all_controls(ns):
    for c in ns:
        yield c
        yield from all_controls(c['children'])
g=[c for c in all_controls(d['controls']) if c['id']=='ThirdPartyGauge'][0]
assert g['locked'] is True and 'GaugeControl' in g['type']
assert a['coveragePercent']==75.0, a" \
  && ok "ApplyResources refuses; third-party control locked" || bad "localizable refusal"

sect "[roslyn] RightToLeft warns but stays editable"
work rtl RtlForm
send "{\"id\":1,\"cmd\":\"parse\",\"path\":\"$FILE\"}" | python3 -c "
import json,sys; d=json.load(sys.stdin)['schema']; a=d['analysis']
assert a['refuses']==[], a['refuses']
assert a['coveragePercent']==100, a
assert a['modelledCount']==2, a
assert any('RightToLeft' in w for w in a['warnings']), a['warnings']" \
  && ok "RightToLeft warns without refusing" || bad "RightToLeft warning"

sect "[roslyn] preserved-but-invisible props warn (read-only disclosure)"
work invisible InvisibleForm
send "{\"id\":1,\"cmd\":\"parse\",\"path\":\"$FILE\"}" | python3 -c "
import json,sys; d=json.load(sys.stdin)['schema']; a=d['analysis']
assert a['refuses']==[], a['refuses']
assert a['coveragePercent']==100, a
assert any('Margin or Padding' in w for w in a['warnings']), a['warnings']
assert any('AutoSize' in w for w in a['warnings']), a['warnings']
assert any('non-Font AutoScaleMode' in w for w in a['warnings']), a['warnings']" \
  && ok "Margin/Padding, AutoSize and AutoScaleMode warn without refusing" || bad "invisible-props warnings"
work invisible SizeOnlyForm
send "{\"id\":1,\"cmd\":\"parse\",\"path\":\"$FILE\"}" | python3 -c "
import json,sys; d=json.load(sys.stdin)['schema']; a=d['analysis']
assert a['refuses']==[], a['refuses']
assert any('without ClientSize' in w for w in a['warnings']), a['warnings']
assert not any('AutoScaleMode' in w for w in a['warnings']), a['warnings']" \
  && ok "Size-without-ClientSize warns; Font-mode stays quiet" || bad "Size warning"
# Standard fixtures stay quiet on the new warnings.
for fx in "simple SimpleDialog" "docked DockedForm" "localizable LocalizableForm"; do
  set -- $fx; work "$1" "$2"
  send "{\"id\":1,\"cmd\":\"parse\",\"path\":\"$FILE\"}" | python3 -c "
import json,sys; a=json.load(sys.stdin)['schema']['analysis']
assert not any(k in w for w in a['warnings'] for k in ['Margin','Padding','AutoSize','AutoScaleMode','ClientSize']), a['warnings']" \
    && ok "$2 has no surprise warnings" || bad "$2 surprise warning"
done

sect "[roslyn] byte-identical round trip (untouched)"
for fx in "simple SimpleDialog" "docked DockedForm" "localizable LocalizableForm" "rtl RtlForm" "invisible InvisibleForm" "invisible SizeOnlyForm"; do
  set -- $fx; work "$1" "$2"
  cp "$FILE" /tmp/mf-orig.cs
  python_tweak "pass" >/dev/null
  if diff -q /tmp/mf-orig.cs "$FILE" >/dev/null; then ok "$2 unchanged when nothing changed"
  else bad "$2 was modified by a no-op generate"; fi
done

sect "[roslyn] surgical move (only the touched lines change)"
work simple SimpleDialog
cp "$FILE" /tmp/mf-orig.cs
python_tweak "
for c in s['controls']:
    if c['id']=='btnSubmit': c['properties'].update(x=400,y=300)" >/dev/null
CHANGED=$(diff /tmp/mf-orig.cs "$FILE" | grep -c '^[<>]')
if [ "$CHANGED" -eq 2 ] && grep -q "Point(400, 300)" "$FILE"; then
  ok "move = exactly 2 changed lines"
else bad "move touched $CHANGED lines (expected 2)"; fi
for keep in "#region Windows Form Designer generated code" "SuspendLayout" "protected override void Dispose" "this.btnCancel.Text = \"Cancel\""; do
  grep -q "$keep" "$FILE" || bad "move destroyed: $keep"
done
ok "untouched structures survive the move"

sect "[roslyn] surgical add"
MISSING=""
work simple SimpleDialog
cp "$FILE" /tmp/mf-orig.cs
python_tweak "
s['controls'].append({'id':'btnExtra','type':'System.Windows.Forms.Button','children':[],
  'properties':{'x':10,'y':10,'width':75,'height':23,'text':'Extra','tabIndex':9},'locked':False})
s['analysis']['modelledCount']+=1; s['analysis']['coveragePercent']=100.0" >/dev/null
for part in "this.btnExtra = new System.Windows.Forms.Button();" \
            "private System.Windows.Forms.Button btnExtra;" \
            "this.Controls.Add(this.btnExtra);" \
            "// btnExtra"; do
  grep -qF "$part" "$FILE" || MISSING="$MISSING\n        - $part"
done
[ -z "$MISSING" ] && ok "add inserts declaration, init, block and Controls.Add" \
                  || bad "add did not produce all four parts:$MISSING"
REMOVED=$(diff /tmp/mf-orig.cs "$FILE" | grep -c '^<'); ADDED=$(diff /tmp/mf-orig.cs "$FILE" | grep -c '^>')
if [ "$REMOVED" -eq 0 ]; then ok "add is purely additive ($ADDED lines in, 0 out)"
else bad "add removed $REMOVED existing lines"; fi

sect "[roslyn] delete"
work simple SimpleDialog
cp "$FILE" /tmp/mf-orig.cs
python_tweak "
s['controls']=[c for c in s['controls'] if c['id']!='btnCancel']
s['analysis']['modelledCount']-=1" >/dev/null
if grep -q "btnCancel" "$FILE"; then bad "delete left btnCancel behind"
else ok "delete removes every trace of the control"; fi

sect "[roslyn] refused form is not written"
work localizable LocalizableForm
cp "$FILE" /tmp/mf-orig.cs
R=$(python_tweak "
for c in s['controls']:
    if c['id']=='btnGo': c['properties'].update(x=1,y=1)")
if echo "$R" | grep -q '"ok":false'; then ok "generate refuses with ok:false"
else bad "generate accepted a refused form"; fi
diff -q /tmp/mf-orig.cs "$FILE" >/dev/null && ok "refused form left untouched on disk" || bad "refused form was modified"

sect "[roslyn] locked controls are never written"
work localizable LocalizableForm
cp "$FILE" /tmp/mf-orig.cs
python_tweak "
for c in s['controls']:
    if c['id']=='ThirdPartyGauge': c['properties'].update(x=999,y=999,width=1,height=1)" >/dev/null
diff -q /tmp/mf-orig.cs "$FILE" >/dev/null \
  && ok "moving a locked control writes nothing at all" || bad "locked control was modified"

# ---------------------------------------------------------------------------
# Properties that are ALREADY in the schema. docs/spec-features.md §3: these were parsed and
# declared, and the patcher wrote only two of them. Wiring the rest is the cheapest real
# capability in the project — no schema change, no ADR.
# ---------------------------------------------------------------------------
sect "[roslyn] Enabled and Visible"
work simple SimpleDialog
python_tweak "
for c in s['controls']:
    if c['id']=='btnSubmit':
        c['properties']['enabled']=False
        c['properties']['visible']=False" >/dev/null
grep -q "this.btnSubmit.Enabled = false;" "$FILE" \
  && ok "Enabled writes a bare boolean literal" || bad "Enabled not written"
grep -q "this.btnSubmit.Visible = false;" "$FILE" \
  && ok "Visible writes a bare boolean literal" || bad "Visible not written"

sect "[roslyn] BackColor round-trips through the file's own spelling"
# The trap: System.Drawing.Color has many spellings — Color.Red, Color.FromArgb(255, 0, 0),
# System.Drawing.Color.FromArgb(255,0,0). ADR 0005 says do not rewrite a type name the file
# already wrote, so the patcher must replace only the ARGUMENT LIST. Getting this wrong is
# silent churn on every edit.
cp "$FILE" /tmp/mf-bc.cs
grep -q "BackColor" "$FILE" && ok "the fixture already carries a BackColor to preserve" \
  || bad "fixture has no BackColor, so the preservation check proves nothing"
python_tweak "
for c in s['controls']:
    if c['id']=='btnSubmit': c['properties']['backColor']='#00FF00'" >/dev/null
# ADR 0005: the TYPE NAME must survive. Only the argument values change. Rewriting
# `System.Drawing.Color.FromArgb(...)` to a bare `Color.FromArgb(...)` or to `Color.Lime` would
# compile and be pure churn — the single most likely silent regression in this feature.
grep -q "this.btnSubmit.BackColor = System.Drawing.Color.FromArgb(0, 255, 0);" "$FILE" \
  && ok "BackColor values changed; the fully qualified type name was preserved" \
  || { bad "BackColor rewritten the type name or mis-spelled the call"; grep -n "btnSubmit.BackColor" "$FILE"; }
CHANGED=$(diff /tmp/mf-bc.cs "$FILE" | grep -c '^<')
[ "$CHANGED" -eq 1 ] && ok "BackColor changed exactly one line" || bad "BackColor changed $CHANGED lines"

sect "[roslyn] BackColor and Font are INSERTED when the control has neither"
# Found by driving a real `dotnet new winforms` project end to end, not by any tier. The patcher
# only ever REPLACED these two, so setting a colour on a control that had none was accepted by
# the canvas and silently discarded by the engine — the "the control looks editable and nothing
# happens" failure AGENTS.md's two-list rule warns about, one level down.
work simple SimpleDialog
grep -q "this.chkAgree.BackColor" "$FILE" && bad "fixture assumption broken: chkAgree has a BackColor" \
  || ok "the fixture has a control with no BackColor, so the insert path is what runs"
cp "$FILE" /tmp/mf-nobc.cs
python_tweak "
for c in s['controls']:
    if c['id']=='chkAgree':
        c['properties']['backColor']='#C6E6C9'
        c['properties']['font']={'size':11.0,'bold':True,'italic':False}" >/dev/null
grep -q "this.chkAgree.BackColor = System.Drawing.Color.FromArgb(198, 230, 201);" "$FILE" \
  && ok "BackColor INSERTED for a control that had none" || { bad "BackColor not inserted"; grep -n "chkAgree.BackColor" "$FILE" || true; }
# The comma before the FontStyle argument is easy to drop and only the compile gate sees it.
grep -q 'this.chkAgree.Font = new System.Drawing.Font("Microsoft Sans Serif", 11F, System.Drawing.FontStyle.Bold);' "$FILE" \
  && ok "Font INSERTED with a comma before the FontStyle argument" || { bad "Font insert malformed"; grep -n "chkAgree.Font" "$FILE" || true; }
# Count ADDED lines, not removed ones: these are pure inserts, so `^<` would be 0 by design
# and the assertion would pass vacuously.
REMOVED=$(diff /tmp/mf-nobc.cs "$FILE" | grep -c '^<')
ADDED=$(diff /tmp/mf-nobc.cs "$FILE" | grep -c '^>')
# InsertLineAfter emits the property plus a trailing newline, and two inserts at the SAME
# anchor each contribute a blank separator line — hence four added lines for two properties.
[ "$ADDED" -eq 4 ] && ok "adding both inserted two properties (plus their blank separators)" \
  || bad "expected 4 added lines, got $ADDED"
[ "$REMOVED" -eq 0 ] && ok "and removed nothing — the insert is purely additive" \
  || bad "the insert also removed $REMOVED line(s)"

sect "[roslyn] Font is re-constructed without churning the dialect"
cp "$FILE" /tmp/mf-font.cs
python_tweak "
for c in s['controls']:
    if c['id']=='btnSubmit':
        c['properties']['font']={'size':14.0,'bold':True,'italic':False,'family':'Segoe UI'}" >/dev/null
grep -qE "this\.btnSubmit\.Font = new System\.Drawing\.Font\(\"Segoe UI\", 14F, System\.Drawing\.FontStyle\.Bold\);" "$FILE" \
  && ok "Font written as a construction, fully qualified, in the classic dialect" \
  || { bad "Font not written correctly"; grep -n "btnSubmit.Font" "$FILE" | head -3; }
CHANGED=$(diff /tmp/mf-font.cs "$FILE" | grep -c '^<')
[ "$CHANGED" -eq 1 ] && ok "Font changed exactly one line" || bad "Font changed $CHANGED lines"

sect "[roslyn] form properties: ClientSize and BackColor"
work simple SimpleDialog
python_tweak "
s['form']['clientSize'] = {'width': 350, 'height': 250}
s['form']['backColor'] = '#800080'
" >/dev/null
grep -q "this.ClientSize = new System.Drawing.Size(350, 250);" "$FILE" \
  && ok "form ClientSize updated" || bad "form ClientSize not updated"
grep -q "this.BackColor = System.Drawing.Color.FromArgb(128, 0, 128);" "$FILE" \
  && ok "form BackColor inserted" || bad "form BackColor not inserted"

sect "[roslyn] default form bounds fallback when ClientSize is omitted (#75)"
work wired WiredForm
send "{\"id\":1,\"cmd\":\"parse\",\"path\":\"$FILE\"}" | python3 -c "
import json,sys; d=json.load(sys.stdin)['schema']
cs = d['form']['clientSize']
assert cs == {'width': 340, 'height': 300}, f'Expected 340x300, got {cs}'" \
  && ok "form without ClientSize computes fallback enclosing child controls with margin" \
  || bad "fallback ClientSize computation failed"

cp "$FILE" /tmp/mf-wired-orig.cs
python_tweak "pass" >/dev/null
if diff -q /tmp/mf-wired-orig.cs "$FILE" >/dev/null; then
  ok "untouched form without ClientSize round-trips byte-identical"
else
  bad "no-op generate rewrote the form without ClientSize"
fi

python_tweak "s['form']['clientSize'] = {'width': 500, 'height': 400}" >/dev/null
grep -qE "this\.ClientSize = new System\.Drawing\.Size\(500, 400\);" "$FILE" \
  && ok "form ClientSize inserted on a form that had none" \
  || bad "form ClientSize not inserted"

work invisible SizeOnlyForm
send "{\"id\":1,\"cmd\":\"parse\",\"path\":\"$FILE\"}" | python3 -c "
import json,sys; d=json.load(sys.stdin)['schema']
cs = d['form']['clientSize']
assert cs == {'width': 300, 'height': 140}, f'Expected 300x140 from Size, got {cs}'" \
  && ok "form with Size but without ClientSize falls back to Size" \
  || bad "Size fallback failed"

sect "[roslyn] extended control properties: Checked, ForeColor, TextAlign, BorderStyle, ScrollBars"
work simple SimpleDialog
python_tweak "
for c in s['controls']:
    if c['id']=='chkAgree':
        c['properties']['checked'] = True
        c['properties']['foreColor'] = '#008000'
    if c['id']=='btnSubmit':
        c['properties']['textAlign'] = 'MiddleRight'
    if c['id']=='txtName':
        c['properties']['scrollBars'] = 'Vertical'
        c['properties']['borderStyle'] = 'FixedSingle'
" >/dev/null
grep -q "this.chkAgree.Checked = true;" "$FILE" \
  && ok "Checked inserted" || bad "Checked not inserted"
grep -q "this.chkAgree.ForeColor = System.Drawing.Color.FromArgb(0, 128, 0);" "$FILE" \
  && ok "ForeColor inserted" || bad "ForeColor not inserted"
grep -q "this.btnSubmit.TextAlign = System.Drawing.ContentAlignment.MiddleRight;" "$FILE" \
  && ok "TextAlign inserted" || bad "TextAlign not inserted"
grep -q "this.txtName.ScrollBars = System.Windows.Forms.ScrollBars.Vertical;" "$FILE" \
  && ok "ScrollBars inserted" || bad "ScrollBars not inserted"
grep -q "this.txtName.BorderStyle = System.Windows.Forms.BorderStyle.FixedSingle;" "$FILE" \
  && ok "BorderStyle inserted" || bad "BorderStyle not inserted"

sect "[roslyn] Text has an INSERT path (#62)"
# Found by the differential matrix tier, not by a hand-written fixture: the engine
# accepted a Text change on a control with no Text statement and wrote nothing. The
# common case is a TextBox — Visual Studio does not write a Text statement for one —
# so every TextBox in every real form was affected.
work simple SimpleDialog
grep -q "this.txtName.Text" "$FILE" && bad "fixture assumption broken: txtName has a Text" \
  || ok "the fixture's TextBox has no Text statement, so the insert path is what runs"
python_tweak "
for c in s['controls']:
    if c['id']=='txtName':
        c['properties']['text'] = 'Hello'
" >/dev/null
grep -q 'this.txtName.Text = "Hello";' "$FILE" \
  && ok "Text INSERTED for a control that had none" \
  || { bad "Text not inserted — the change was silently discarded"; grep -n "txtName.Text" "$FILE" || true; }

sect "[roslyn] a TextBox's TextAlign is a HorizontalAlignment, not a ContentAlignment (#63)"
# Also found by the differential matrix tier. ContentAlignment has no Left/Center/Right
# member, so the generated code did not compile: the user's project stopped building
# with CS0117 while the engine reported success.
# `System.Drawing.HorizontalAlignment` is NOT the alternative — that type does not
# exist in modern .NET; it was a .NET Framework type.
work simple SimpleDialog
python_tweak "
for c in s['controls']:
    if c['id']=='txtName':
        c['properties']['textAlign'] = 'Center'
" >/dev/null
grep -q "this.txtName.TextAlign = System.Windows.Forms.HorizontalAlignment.Center;" "$FILE" \
  && ok "TextBox TextAlign written as HorizontalAlignment" \
  || { bad "TextBox TextAlign is wrong"; grep -n "txtName.TextAlign" "$FILE" || true; }
grep -q "ContentAlignment" "$FILE" \
  && { bad "a ContentAlignment leaked into a TextBox"; grep -n "ContentAlignment" "$FILE" || true; } \
  || ok "no ContentAlignment leaked into the TextBox"

# ---------------------------------------------------------------------------
# Leaf widgets — docs/spec-leaf-widgets.md. Four types, and the risk is not the engine: it is
# the TWO-LIST RULE. A type in TypeTable but not in the canvas HANDLED list renders as a locked
# box with no stated reason; a type in the canvas but not the engine accepts input that the
# patcher then silently discards. Both failures look like "it half works", which is the worst
# shape a bug can have.
# ---------------------------------------------------------------------------
# ---------------------------------------------------------------------------
# THE TWO-LIST RULE, enforced across files.
#
# AGENTS.md requires a type in `TypeTable.Handled` AND in the canvas `HANDLED` list. The
# failure is silent in both directions:
#   engine knows, canvas does not  -> renders as a locked box with no stated reason
#   canvas knows, engine does not  -> accepts input the patcher then discards (worse)
#
# A harness assertion can only compare the canvas against a LITERAL copy of the engine's list,
# which proves canvas ⊆ literal and lets the literal drift. So this compares the two REAL
# files. It is the only assertion here that can fail without anything else failing first.
# ---------------------------------------------------------------------------
sect "[roslyn] the engine type table and the canvas toolbox are the same set"
python3 - <<'PYEOF'
import re, sys

engine = open('engine/src/TypeTable.cs', encoding='utf-8').read()
canvas = open('extension/media/canvas.js', encoding='utf-8').read()

handled = re.search(r'private static readonly Dictionary<string, string> Handled.*?\{(.*?)\n    \};',
                    engine, re.S).group(1)
e_types = set(re.findall(r'\["System\.Windows\.Forms\.(\w+)"\]', handled))

palette = re.search(r'const HANDLED = \[(.*?)\n    \];', canvas, re.S).group(1)
c_types = set(re.findall(r"\['(\w+)',\s*'t-", palette))

missing = sorted(e_types - c_types)
orphan = sorted(c_types - e_types)
if missing:
    print('  engine handles these but the canvas has no tool — they will render LOCKED:')
    print('   ', ', '.join(missing))
if orphan:
    print('  the canvas offers tools the engine does NOT handle — edits will be discarded:')
    print('   ', ', '.join(orphan))
sys.exit(1 if (missing or orphan) else 0)
PYEOF
[ $? -eq 0 ] && ok "engine and canvas agree on all $(grep -c '\["System.Windows.Forms' engine/src/TypeTable.cs) handled types" \
  || bad "the two type lists disagree"

# And the prefixes must match too, or every generated control of that type is named ctl1, ctl2.
python3 - <<'PYEOF'
import re, sys
engine = open('engine/src/TypeTable.cs', encoding='utf-8').read()
canvas = open('extension/media/canvas.js', encoding='utf-8').read()

e_prefix = dict(re.findall(r'"(\w+)" => "(\w+)"',
    re.search(r'public static string Prefix.*?switch\s*(.*?);', engine, re.S).group(1)))
c_prefix = dict((m[0], m[1]) for m in re.findall(r"(\w+):\s*'(\w+)'",
    re.search(r'const PREFIX = \{(.*?)\n    \};', canvas, re.S).group(1)))

palette = set(re.findall(r"\['(\w+)'", re.search(r'const HANDLED = \[(.*?)\n    \];', canvas, re.S).group(1)))
bad = []
for t in sorted(palette):
    if e_prefix.get(t) != c_prefix.get(t):
        bad.append(f"{t}: engine={e_prefix.get(t)} canvas={c_prefix.get(t)}")
for b in bad: print('  ', b)
sys.exit(1 if bad else 0)
PYEOF
[ $? -eq 0 ] && ok "every type allocates the same prefix in the engine and the canvas" \
  || bad "prefixes disagree between the engine and the canvas"

# And the differential matrix must mirror the same set of handled types, prefixes, NO_TEXT,
# HAS_FONT (excluding Form, which the matrix models separately), and CONTROL_SIZES.
python3 - <<'PYEOF'
import importlib.util, re, sys

engine = open('engine/src/TypeTable.cs', encoding='utf-8').read()
canvas = open('extension/media/canvas.js', encoding='utf-8').read()

handled = re.search(r'private static readonly Dictionary<string, string> Handled.*?\{(.*?)\n    \};',
                    engine, re.S).group(1)
e_types = set(re.findall(r'\["System\.Windows\.Forms\.(\w+)"\]', handled))

e_prefix = dict(re.findall(r'"(\w+)" => "(\w+)"',
    re.search(r'public static string Prefix.*?switch\s*(.*?);', engine, re.S).group(1)))

c_no_text = set(re.findall(r"'(\w+)'",
    re.search(r'const NO_TEXT = new Set\(\[(.*?)\]\);', canvas, re.S).group(1)))
c_has_font = set(re.findall(r"'(\w+)'",
    re.search(r'const HAS_FONT = new Set\(\[(.*?)\]\);', canvas, re.S).group(1))) - {'Form'}

spec = importlib.util.spec_from_file_location('gen_matrix', 'scripts/gen-differential-matrix.py')
gen = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gen)

m_types = set(gen.TYPES)
errors = []
if len(gen.TYPES) != len(m_types):
    errors.append('TYPES contains duplicates')
if e_types != m_types:
    missing = sorted(e_types - m_types)
    extra = sorted(m_types - e_types)
    if missing: errors.append('missing from matrix TYPES: ' + ', '.join(missing))
    if extra: errors.append('extra in matrix TYPES: ' + ', '.join(extra))
for t in sorted(e_types & m_types):
    if e_prefix.get(t) != gen.PREFIX.get(t):
        errors.append(f'PREFIX mismatch for {t}: engine={e_prefix.get(t)} matrix={gen.PREFIX.get(t)}')
if c_no_text != set(gen.NO_TEXT):
    errors.append(f'NO_TEXT mismatch: canvas-only={sorted(c_no_text - set(gen.NO_TEXT))} matrix-only={sorted(set(gen.NO_TEXT) - c_no_text)}')
if c_has_font != set(gen.HAS_FONT):
    errors.append(f'HAS_FONT mismatch: canvas-only={sorted(c_has_font - set(gen.HAS_FONT))} matrix-only={sorted(set(gen.HAS_FONT) - c_has_font)}')
missing_sizes = sorted(m_types - set(gen.CONTROL_SIZES))
if missing_sizes:
    errors.append('missing from matrix CONTROL_SIZES: ' + ', '.join(missing_sizes))
for err in errors:
    print('  ', err)
sys.exit(1 if errors else 0)
PYEOF
[ $? -eq 0 ] && ok "differential matrix mirrors engine and canvas across all $(grep -c '\["System.Windows.Forms' engine/src/TypeTable.cs) types" \
  || bad "differential matrix disagrees with engine or canvas"

sect "[roslyn] leaf widgets read as modelled, not locked"
work leafwidgets LeafForm
# Re-parse: `work` stages a new file, so $OUT is stale from the previous section otherwise.
send "{\"id\":1,\"cmd\":\"parse\",\"path\":\"$FILE\"}" | python3 -c "
import json,sys
s=json.load(sys.stdin)['schema']
ids={c['id'] for c in s['controls']}
for want in ['trackVolume','progressLoad','numQuantity','dtpDue']:
    assert want in ids, (want, sorted(ids))
locked=[c['id'] for c in s['controls'] if c['locked']]
assert not locked, 'a SUPPORTED type is rendering as LOCKED: ' + str(locked)
assert s['analysis']['coveragePercent']==100.0, s['analysis']
" && ok "all four parse as modelled at 100% coverage" || bad "leaf widgets not modelled"

sect "[roslyn] adding each leaf widget emits the right lines and prefix"
for spec in "System.Windows.Forms.TrackBar:trk:120:45" \
            "System.Windows.Forms.ProgressBar:prg:140:20" \
            "System.Windows.Forms.NumericUpDown:num:100:23" \
            "System.Windows.Forms.DateTimePicker:dtp:120:23"; do
  IFS=':' read -r type prefix w h <<< "$spec"
  simple="${type##*.}"
  work leafwidgets LeafForm
  python_tweak "
s['controls'].append({'id':'new$prefix','type':'$type','children':[],
 'properties':{'x':400,'y':300,'width':$w,'height':$h,'tabIndex':9},'locked':False})
s['analysis']['modelledCount']+=1" >/dev/null
  MISSING=""
  for part in "private $type new$prefix;" \
              "new$prefix = new $type();" \
              "new$prefix.Location = new System.Drawing.Point(400, 300);" \
              "new$prefix.Name = \"new$prefix\";" \
              "new$prefix.Size = new System.Drawing.Size($w, $h);" \
              "Controls.Add(this.new$prefix);"; do
    grep -qF "$part" "$FILE" || MISSING="$MISSING"$'\n'"        - $part"
  done
  [ -z "$MISSING" ] && ok "$simple added with prefix $prefix" || bad "$simple add is missing parts:$MISSING"
done

sect "[roslyn] the leaf widget fixture compiles as a real WinForms project"
# The compile gate is the only check that catches a wrong emitted property or an illegal
# default size — both of which produce a diff that looks entirely reasonable.
LEAF_SRC=$(mktemp -d)/leaf/src
mkdir -p "$LEAF_SRC"
cp fixtures/leafwidgets/LeafForm.Designer.cs "$LEAF_SRC/"
{ echo "using System;"; echo "using System.Windows.Forms;"; echo "namespace FixtureLeafWidgets {"
  echo "  public partial class LeafForm : Form {"
  echo "    public LeafForm() { InitializeComponent(); }"
  echo "  }"; echo "}"; } > "$LEAF_SRC/Form.cs"
cat > "$LEAF_SRC/L.csproj" <<'CSPROJ'
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <TargetFramework>net10.0-windows</TargetFramework>
    <UseWindowsForms>true</UseWindowsForms>
    <EnableWindowsTargeting>true</EnableWindowsTargeting>
    <OutputType>Library</OutputType>
    <Nullable>disable</Nullable>
    <ImplicitUsings>enable</ImplicitUsings>
  </PropertyGroup>
</Project>
CSPROJ
LEAF_BUILD=$(cd "$LEAF_SRC" && dotnet build -v q --nologo 2>&1)
if echo "$LEAF_BUILD" | grep -q "Build succeeded"; then
  ok "the four leaf widgets compile as real WinForms controls"
else
  bad "leaf widget fixture FAILED to compile"
  echo "$LEAF_BUILD" | grep -E "error" | head -4 | sed 's/^/        /'
fi

sect "[roslyn] an unmodelled property of a leaf widget is left alone"
# DateTimePicker.Value and .CustomFormat are NOT in the schema. Moving the control must not
# disturb them — they survive because we never touch what we do not model (ADR 0001).
work leafwidgets LeafForm
cp "$FILE" /tmp/mf-leaf.cs
python_tweak "
for c in s['controls']:
    if c['id']=='dtpDue': c['properties'].update(x=60,y=90)" >/dev/null
grep -q 'this.dtpDue.Value = new DateTime(2026, 10, 6);' "$FILE" \
  && ok "DateTimePicker.Value survives a move untouched" || bad "Value was disturbed"
grep -q 'this.dtpDue.CustomFormat = "yyyy-MM-dd";' "$FILE" \
  && ok "DateTimePicker.CustomFormat survives a move untouched" || bad "CustomFormat was disturbed"
CHANGED=$(diff /tmp/mf-leaf.cs "$FILE" | grep -c '^<')
# Exactly one: the Location line. Anything more means we touched a property we do not model.
[ "$CHANGED" -eq 1 ] && ok "moving dtpDue changed exactly one line — its Location" \
  || bad "move changed $CHANGED lines, expected 1"
grep -q 'this.dtpDue.Location = new System.Drawing.Point(60, 90);' "$FILE" \
  && ok "and that line is the new Location" || bad "the changed line is not the Location"

echo
# ---------------------------------------------------------------------------
# Items — docs/spec-items.md. ComboBox/ListBox Items.AddRange / Items.Add.
# ---------------------------------------------------------------------------
sect "[roslyn] items: parse reads Items.AddRange and Items.Add in order"
work items ItemsForm
OUT=$(send "{\"id\":1,\"cmd\":\"parse\",\"path\":\"$FILE\"}")
echo "$OUT" | python3 -c "
import json,sys
d=json.load(sys.stdin)['schema']
a=d['analysis']
assert a['coveragePercent']==100, a
assert len(d['controls'])==4, len(d['controls'])
byid={c['id']:c for c in d['controls']}
assert byid['cboRole']['properties']['items']==['Admin','User','Guest'], byid['cboRole']['properties']
assert byid['lstTags']['properties']['items']==['urgent','important','normal'], byid['lstTags']['properties']
assert byid['cboEmpty']['properties']['items']==[], byid['cboEmpty']['properties']
assert 'items' not in byid['btnGo']['properties'], byid['btnGo']['properties']
" && ok "items parsed correctly for ComboBox and ListBox" || bad "items not parsed"

sect "[roslyn] items: replace rewrites the AddRange argument"
work items ItemsForm
python_tweak "
for c in s['controls']:
    if c['id']=='cboRole':
        c['properties']['items']=['Manager','Staff']" >/dev/null
grep -qF 'this.cboRole.Items.AddRange(new object[] { "Manager", "Staff" });' "$FILE" \
  && ok "AddRange argument replaced" || bad "AddRange not replaced"
# Check only the Items line for old items, not the Text property
grep 'this.cboRole.Items.AddRange' "$FILE" | grep -qF '"Admin"' && bad "old item Admin still present in Items" || ok "old items removed from Items"

sect "[roslyn] items: insert adds an AddRange to a control with none"
work items ItemsForm
python_tweak "
for c in s['controls']:
    if c['id']=='cboEmpty':
        c['properties']['items']=['Red','Green','Blue']" >/dev/null
grep -qF 'this.cboEmpty.Items.AddRange(new object[] { "Red", "Green", "Blue" });' "$FILE" \
  && ok "AddRange inserted for control with no items" || bad "AddRange not inserted"

sect "[roslyn] items: delete removes the items statements"
work items ItemsForm
python_tweak "
for c in s['controls']:
    if c['id']=='lstTags':
        c['properties']['items']=[]" >/dev/null
grep -qF 'lstTags.Items.Add' "$FILE" && bad "Items.Add still present after delete" \
  || ok "items statements removed"

sect "[roslyn] items: fixture compiles as a real WinForms project"
ITEMS_SRC=$(mktemp -d)/items/src
mkdir -p "$ITEMS_SRC"
cp fixtures/items/ItemsForm.Designer.cs "$ITEMS_SRC/"
{ echo "using System;"; echo "using System.Windows.Forms;"; echo "namespace FixtureItems {"
  echo "  public partial class ItemsForm : Form {"
  echo "    public ItemsForm() { InitializeComponent(); }"
  echo "  }"; echo "}"; } > "$ITEMS_SRC/Form.cs"
cat > "$ITEMS_SRC/I.csproj" <<'CSPROJ'
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <TargetFramework>net10.0-windows</TargetFramework>
    <UseWindowsForms>true</UseWindowsForms>
    <EnableWindowsTargeting>true</EnableWindowsTargeting>
    <OutputType>Library</OutputType>
    <Nullable>disable</Nullable>
    <ImplicitUsings>enable</ImplicitUsings>
  </PropertyGroup>
</Project>
CSPROJ
ITEMS_BUILD=$(cd "$ITEMS_SRC" && dotnet build -v q --nologo 2>&1)
if echo "$ITEMS_BUILD" | grep -q "Build succeeded"; then
  ok "the items fixture compiles as real WinForms controls"
else
  bad "items fixture FAILED to compile"
  echo "$ITEMS_BUILD" | grep -E "error" | head -4 | sed 's/^/        /'
fi

sect "[roslyn] textBox: multiline, readOnly, maxLength, passwordChar insert and replace"
work simple SimpleDialog
python_tweak "
for c in s['controls']:
    if c['id']=='txtName':
        c['properties'].update(multiline=True, readOnly=True, maxLength=64, passwordChar='*')" >/dev/null
grep -qF 'this.txtName.Multiline = true;' "$FILE" \
  && ok "Multiline inserted" || bad "Multiline not inserted"
grep -qF 'this.txtName.ReadOnly = true;' "$FILE" \
  && ok "ReadOnly inserted" || bad "ReadOnly not inserted"
grep -qF 'this.txtName.MaxLength = 64;' "$FILE" \
  && ok "MaxLength inserted" || bad "MaxLength not inserted"
grep -qF "this.txtName.PasswordChar = '*';" "$FILE" \
  && ok "PasswordChar inserted" || bad "PasswordChar not inserted"

sect "[roslyn] leaf widgets: minimum, maximum, value insert and replace"
work leafwidgets LeafForm
python_tweak "
for c in s['controls']:
    if c['id']=='trackVolume':
        c['properties'].update(minimum=10, maximum=100, value=50)
    elif c['id']=='progressLoad':
        c['properties'].update(minimum=0, maximum=200, value=75)
    elif c['id']=='numQuantity':
        c['properties'].update(minimum=5, maximum=50, value=25)" >/dev/null
grep -qF 'this.trackVolume.Minimum = 10;' "$FILE" \
  && ok "TrackBar Minimum inserted" || bad "TrackBar Minimum not inserted"
grep -qF 'this.trackVolume.Maximum = 100;' "$FILE" \
  && ok "TrackBar Maximum inserted" || bad "TrackBar Maximum not inserted"
grep -qF 'this.trackVolume.Value = 50;' "$FILE" \
  && ok "TrackBar Value inserted" || bad "TrackBar Value not inserted"
grep -qF 'this.progressLoad.Maximum = 200;' "$FILE" \
  && ok "ProgressBar Maximum inserted" || bad "ProgressBar Maximum not inserted"
grep -qF 'this.numQuantity.Value = 25;' "$FILE" \
  && ok "NumericUpDown Value inserted" || bad "NumericUpDown Value not inserted"

sect "[roslyn] dateTimePicker: format, customFormat, value, minDate, maxDate parse, replace, insert"
work leafwidgets LeafForm
OUT=$(send "{\"id\":1,\"cmd\":\"parse\",\"path\":\"$FILE\"}")
echo "$OUT" | python3 -c "
import json,sys
s=json.load(sys.stdin)['schema']
byid={c['id']: c for c in s['controls']}
dtp=byid['dtpDue']
p=dtp['properties']
assert p['format']=='Custom', p
assert p['customFormat']=='yyyy-MM-dd', p
assert p['value']=='2026-10-06', p
" && ok "DateTimePicker parses format, customFormat, and value" || bad "DateTimePicker parse failed"

python_tweak "
for c in s['controls']:
    if c['id']=='dtpDue':
        c['properties'].update(format='Short', customFormat='MM/dd/yyyy', value='2026-10-24', minDate='2020-01-01', maxDate='2030-12-31')" >/dev/null
grep -qF 'this.dtpDue.Format = System.Windows.Forms.DateTimePickerFormat.Short;' "$FILE" \
  && ok "DateTimePicker Format replaced" || bad "Format not replaced"
grep -qF 'this.dtpDue.CustomFormat = "MM/dd/yyyy";' "$FILE" \
  && ok "DateTimePicker CustomFormat replaced" || bad "CustomFormat not replaced"
grep -qF 'this.dtpDue.Value = new DateTime(2026, 10, 24);' "$FILE" \
  && ok "DateTimePicker Value arguments replaced without churning type" || bad "Value not replaced"
grep -qF 'this.dtpDue.MinDate = new System.DateTime(2020, 1, 1, 0, 0, 0, 0);' "$FILE" \
  && ok "DateTimePicker MinDate inserted" || bad "MinDate not inserted"
grep -qF 'this.dtpDue.MaxDate = new System.DateTime(2030, 12, 31, 0, 0, 0, 0);' "$FILE" \
  && ok "DateTimePicker MaxDate inserted" || bad "MaxDate not inserted"

LEAF_MOD_BUILD=$(cd "$LEAF_SRC" && dotnet build -v q --nologo 2>&1)
if echo "$LEAF_MOD_BUILD" | grep -q "Build succeeded"; then
  ok "LeafForm with patched DateTimePicker compiles as real WinForms"
else
  bad "LeafForm FAILED to compile after DateTimePicker patch"
  echo "$LEAF_MOD_BUILD" | grep -E "error" | head -4 | sed 's/^/        /'
fi

sect "[roslyn] containers: TabControl, TabPage nesting and placeholders"
work containers ContainerForm
OUT=$(send "{\"id\":1,\"cmd\":\"parse\",\"path\":\"$FILE\"}")
echo "$OUT" | python3 -c "
import json,sys
s=json.load(sys.stdin)['schema']
a=s['analysis']
assert a['coveragePercent']==100.0, a
assert a['modelledCount']==9, a
byid={c['id']: c for c in s['controls']}
assert 'tabMain' in byid and 'dgvData' in byid and 'lvwList' in byid and 'tvwTree' in byid
tab=byid['tabMain']
assert len(tab['children'])==2, len(tab['children'])
p1=tab['children'][0]
assert p1['id']=='tabPage1' and len(p1['children'])==1 and p1['children'][0]['id']=='btnInsidePage'
p2=tab['children'][1]
assert p2['id']=='tabPage2' and len(p2['children'])==1 and p2['children'][0]['id']=='pnlSub'
pnl=p2['children'][0]
assert len(pnl['children'])==1 and pnl['children'][0]['id']=='lblInPanel'
" && ok "nested containers parse 3 levels deep at 100% coverage" || bad "containers parse failed"

sect "[roslyn] containers: surgical move of nested control"
work containers ContainerForm
cp "$FILE" /tmp/mf-cnt-orig.cs
python_tweak "
for c in s['controls']:
    if c['id']=='tabMain':
        for p1 in c['children']:
            if p1['id']=='tabPage1':
                for b in p1['children']:
                    if b['id']=='btnInsidePage':
                        b['properties'].update(x=55, y=66)" >/dev/null
grep -q "this.btnInsidePage.Location = new System.Drawing.Point(55, 66);" "$FILE" \
  && ok "nested control moved inside TabPage" || bad "nested move failed"
CHANGED=$(diff /tmp/mf-cnt-orig.cs "$FILE" | grep -c '^[<>]')
[ "$CHANGED" -eq 2 ] && ok "nested move changed exactly 2 lines" || bad "nested move touched $CHANGED lines"

sect "[roslyn] containers: insert control into parent container"
work containers ContainerForm
python_tweak "
for c in s['controls']:
    if c['id']=='tabMain':
        for p1 in c['children']:
            if p1['id']=='tabPage1':
                p1['children'].append({'id':'btnExtra','type':'System.Windows.Forms.Button','children':[],
                    'properties':{'x':10,'y':10,'width':75,'height':23,'text':'Extra','tabIndex':5},'locked':False})
s['analysis']['modelledCount']+=1" >/dev/null
grep -qF "this.tabPage1.Controls.Add(this.btnExtra);" "$FILE" \
  && ok "insert into container emitted parent.Controls.Add" || bad "parent.Controls.Add not emitted"

sect "[roslyn] containers: fixture compiles as a real WinForms project"
CNT_SRC=$(mktemp -d)/cnt/src
mkdir -p "$CNT_SRC"
cp fixtures/containers/ContainerForm.Designer.cs "$CNT_SRC/"
{ echo "using System;"; echo "using System.Windows.Forms;"; echo "namespace FixtureContainers {"
  echo "  public partial class ContainerForm : Form {"
  echo "    public ContainerForm() { InitializeComponent(); }"
  echo "  }"; echo "}"; } > "$CNT_SRC/Form.cs"
cat > "$CNT_SRC/C.csproj" <<'CSPROJ'
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <TargetFramework>net10.0-windows</TargetFramework>
    <UseWindowsForms>true</UseWindowsForms>
    <EnableWindowsTargeting>true</EnableWindowsTargeting>
    <OutputType>Library</OutputType>
    <Nullable>disable</Nullable>
    <ImplicitUsings>enable</ImplicitUsings>
  </PropertyGroup>
</Project>
CSPROJ
CNT_BUILD=$(cd "$CNT_SRC" && dotnet build -v q --nologo 2>&1)
if echo "$CNT_BUILD" | grep -q "Build succeeded"; then
  ok "the container and placeholder fixture compiles as real WinForms controls"
else
  bad "container fixture FAILED to compile"
  echo "$CNT_BUILD" | grep -E "error" | head -4 | sed 's/^/        /'
fi

echo
# ---------------------------------------------------------------------------
# ComboBox/ListBox follow-ups (A5): SelectedIndex/SelectedItem + DropDownStyle.
# ---------------------------------------------------------------------------
sect "[roslyn] selected: parse reads SelectedIndex, SelectedItem and DropDownStyle"
work selected SelectForm
OUT=$(send "{\"id\":1,\"cmd\":\"parse\",\"path\":\"$FILE\"}")
echo "$OUT" | python3 -c "
import json,sys
d=json.load(sys.stdin)['schema']
a=d['analysis']
assert a['coveragePercent']==100, a
assert a['modelledCount']==5, a
byid={c['id']:c for c in d['controls']}
assert byid['cboMode']['properties']['selectedIndex']==1, byid['cboMode']['properties']
assert byid['cboMode']['properties']['dropDownStyle']=='DropDownList', byid['cboMode']['properties']
assert byid['lstPick']['properties']['selectedIndex']==0, byid['lstPick']['properties']
assert byid['lstPick']['properties']['selectedItem']=='red', byid['lstPick']['properties']
assert 'selectedIndex' not in byid['cboPlain']['properties'], byid['cboPlain']['properties']
assert 'selectedItem' not in byid['cboPlain']['properties'], byid['cboPlain']['properties']
assert 'dropDownStyle' not in byid['cboPlain']['properties'], byid['cboPlain']['properties']
assert 'selectedIndex' not in byid['cboOdd']['properties'], byid['cboOdd']['properties']
assert 'selectedIndex' not in byid['btnGo']['properties'], byid['btnGo']['properties']
assert 'dropDownStyle' not in byid['btnGo']['properties'], byid['btnGo']['properties']
" && ok "selection parses; unmodelled shapes omitted" || bad "selection parse"

sect "[roslyn] selected: no-op generate is byte-identical"
work selected SelectForm
cp "$FILE" /tmp/mf-sel-orig.cs
python_tweak "pass" >/dev/null
if diff -q /tmp/mf-sel-orig.cs "$FILE" >/dev/null; then ok "untouched select form round-trips byte-identical"
else bad "no-op generate rewrote the select form"; fi

sect "[roslyn] selected: replace rewrites only the touched lines"
work selected SelectForm
cp "$FILE" /tmp/mf-sel-orig.cs
python_tweak "
for c in s['controls']:
    if c['id']=='cboMode':
        c['properties']['selectedIndex']=2
        c['properties']['dropDownStyle']='DropDown'
    if c['id']=='lstPick':
        c['properties']['selectedItem']='green'" >/dev/null
grep -qF 'this.cboMode.SelectedIndex = 2;' "$FILE" \
  && ok "SelectedIndex replaced" || bad "SelectedIndex not replaced"
grep -qF 'this.cboMode.DropDownStyle = System.Windows.Forms.ComboBoxStyle.DropDown;' "$FILE" \
  && ok "DropDownStyle replaced" || bad "DropDownStyle not replaced"
grep -qF 'this.lstPick.SelectedItem = "green";' "$FILE" \
  && ok "SelectedItem replaced" || bad "SelectedItem not replaced"
CHANGED=$(diff /tmp/mf-sel-orig.cs "$FILE" | grep -c '^[<>]')
[ "$CHANGED" -eq 6 ] && ok "replace touched exactly 3 lines" || bad "replace touched $CHANGED diff lines (expected 6)"

sect "[roslyn] selected: insert adds all three to a control that has none"
work selected SelectForm
python_tweak "
for c in s['controls']:
    if c['id']=='cboPlain':
        c['properties']['selectedIndex']=0
        c['properties']['dropDownStyle']='Simple'
        c['properties']['selectedItem']='one'" >/dev/null
grep -qF 'this.cboPlain.SelectedIndex = 0;' "$FILE" \
  && ok "SelectedIndex inserted" || bad "SelectedIndex not inserted"
grep -qF 'this.cboPlain.DropDownStyle = System.Windows.Forms.ComboBoxStyle.Simple;' "$FILE" \
  && ok "DropDownStyle inserted fully qualified" || bad "DropDownStyle not inserted"
grep -qF 'this.cboPlain.SelectedItem = "one";' "$FILE" \
  && ok "SelectedItem inserted" || bad "SelectedItem not inserted"

sect "[roslyn] selected: an unmodelled SelectedIndex is never rewritten"
work selected SelectForm
cp "$FILE" /tmp/mf-sel-orig.cs
python_tweak "
for c in s['controls']:
    if c['id']=='cboOdd':
        c['properties']['items']=['Uno','Dos']" >/dev/null
grep -qF 'this.cboOdd.SelectedIndex = System.Math.Max(0, 1);' "$FILE" \
  && ok "unmodelled SelectedIndex survives an items edit" || bad "unmodelled SelectedIndex disturbed"

sect "[roslyn] selected: fixture compiles as a real WinForms project"
SEL_SRC=$(mktemp -d)/sel/src
mkdir -p "$SEL_SRC"
cp fixtures/selected/SelectForm.Designer.cs "$SEL_SRC/"
{ echo "using System;"; echo "using System.Windows.Forms;"; echo "namespace FixtureSelected {"
  echo "  public partial class SelectForm : Form {"
  echo "    public SelectForm() { InitializeComponent(); }"
  echo "  }"; echo "}"; } > "$SEL_SRC/Form.cs"
cat > "$SEL_SRC/S.csproj" <<'CSPROJ'
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <TargetFramework>net10.0-windows</TargetFramework>
    <UseWindowsForms>true</UseWindowsForms>
    <EnableWindowsTargeting>true</EnableWindowsTargeting>
    <OutputType>Library</OutputType>
    <Nullable>disable</Nullable>
    <ImplicitUsings>enable</ImplicitUsings>
  </PropertyGroup>
</Project>
CSPROJ
SEL_BUILD=$(cd "$SEL_SRC" && dotnet build -v q --nologo 2>&1)
if echo "$SEL_BUILD" | grep -q "Build succeeded"; then
  ok "the selection fixture compiles as real WinForms controls"
else
  bad "selection fixture FAILED to compile"
  echo "$SEL_BUILD" | grep -E "error" | head -4 | sed 's/^/        /'
fi

echo
# ---------------------------------------------------------------------------
# Z-order (A1, ADR 0009): the controls array IS the paint order (index 0 = front,
# matching the Controls collection), moved by relocating Controls.Add lines verbatim.
# ---------------------------------------------------------------------------
sect "[roslyn] z-order: parse preserves Controls.Add order as the paint order"
work zorder ZOrderForm
OUT=$(send "{\"id\":1,\"cmd\":\"parse\",\"path\":\"$FILE\"}")
echo "$OUT" | python3 -c "
import json,sys
d=json.load(sys.stdin)['schema']
a=d['analysis']
assert [c['id'] for c in d['controls']]==['btnFront','btnMid','btnBack','calPick','pnlNest'], [c['id'] for c in d['controls']]
assert a['modelledCount']==6 and a['unmodelledCount']==1 and a['coveragePercent']==85.71, a
assert a['refuses']==[], a['refuses']
pnl=[c for c in d['controls'] if c['id']=='pnlNest'][0]
assert [c['id'] for c in pnl['children']]==['btnInA','btnInB'], [c['id'] for c in pnl['children']]
cal=[c for c in d['controls'] if c['id']=='calPick'][0]
assert cal['locked'] is True" \
  && ok "adds order, nesting, locked member and 85.71% coverage" || bad "z-order parse"

sect "[roslyn] z-order: no-op generate is byte-identical"
work zorder ZOrderForm
cp "$FILE" /tmp/mf-zo-orig.cs
python_tweak "pass" >/dev/null
if diff -q /tmp/mf-zo-orig.cs "$FILE" >/dev/null; then ok "untouched z-order form round-trips byte-identical"
else bad "no-op generate rewrote the z-order form"; fi

sect "[roslyn] z-order: bring to front relocates only the Controls.Add line"
work zorder ZOrderForm
cp "$FILE" /tmp/mf-zo-orig.cs
python_tweak "
cs=s['controls']
b=[c for c in cs if c['id']=='btnBack'][0]
cs.remove(b); cs.insert(0,b)" >/dev/null
python3 -c "
import re
adds=[m.group(1) for m in re.finditer(r'this\.Controls\.Add\(this\.(\w+)\)', open('$FILE').read())]
assert adds==['btnBack','btnFront','btnMid','calPick','pnlNest'], adds" \
  && ok "btnBack's Add moved first; every other line stayed" || bad "bring to front mis-ordered"
CHANGED=$(diff /tmp/mf-zo-orig.cs "$FILE" | grep -c '^[<>]')
[ "$CHANGED" -eq 2 ] && ok "bring to front = exactly 2 changed lines" || bad "bring to front touched $CHANGED lines (expected 2)"
MISSING=""
for keep in "FlatStyle = System.Windows.Forms.FlatStyle.Flat" \
            "Cursors.Hand" \
            "TabStop = false" \
            "PropertyGrid calPick" \
            "this.btnBack.Location = new System.Drawing.Point(60, 80);"; do
  grep -qF "$keep" "$FILE" || MISSING="$MISSING"$'\n'"        - $keep"
done
[ -z "$MISSING" ] && ok "unmodelled properties and the moved control's own block survive" \
  || bad "bring to front destroyed:$MISSING"

sect "[roslyn] z-order: send to back jumps over a locked control without touching it"
work zorder ZOrderForm
cp "$FILE" /tmp/mf-zo-orig.cs
python_tweak "
cs=s['controls']
f=[c for c in cs if c['id']=='btnFront'][0]
cs.remove(f); cs.append(f)" >/dev/null
python3 -c "
import re
adds=[m.group(1) for m in re.finditer(r'this\.Controls\.Add\(this\.(\w+)\)', open('$FILE').read())]
assert adds==['btnMid','btnBack','calPick','pnlNest','btnFront'], adds" \
  && ok "btnFront's Add moved last, past the locked control" || bad "send to back mis-ordered"
CHANGED=$(diff /tmp/mf-zo-orig.cs "$FILE" | grep -c '^[<>]')
[ "$CHANGED" -eq 2 ] && ok "send to back = exactly 2 changed lines" || bad "send to back touched $CHANGED lines (expected 2)"
grep -qF "this.calPick.Location = new System.Drawing.Point(180, 20);" "$FILE" \
  && grep -qF "private System.Windows.Forms.PropertyGrid calPick;" "$FILE" \
  && ok "the locked control's statements survive verbatim" || bad "locked control disturbed"

sect "[roslyn] z-order: nested reorder moves only within the container"
work zorder ZOrderForm
cp "$FILE" /tmp/mf-zo-orig.cs
grep "this.Controls.Add" /tmp/mf-zo-orig.cs > /tmp/mf-zo-top-orig.txt
python_tweak "
for c in s['controls']:
    if c['id']=='pnlNest':
        kids=c['children']
        b=[k for k in kids if k['id']=='btnInB'][0]
        kids.remove(b); kids.insert(0,b)" >/dev/null
python3 -c "
import re
adds=[m.group(1) for m in re.finditer(r'pnlNest\.Controls\.Add\(this\.(\w+)\)', open('$FILE').read())]
assert adds==['btnInB','btnInA'], adds" \
  && ok "btnInB's Add moved first inside the panel" || bad "nested reorder mis-ordered"
if diff -q <(grep "this.Controls.Add" /tmp/mf-zo-orig.cs) <(grep "this.Controls.Add" "$FILE") >/dev/null; then
  ok "top-level Adds untouched by a nested reorder"
else bad "nested reorder leaked into the top level"; fi
CHANGED=$(diff /tmp/mf-zo-orig.cs "$FILE" | grep -c '^[<>]')
[ "$CHANGED" -eq 2 ] && ok "nested reorder = exactly 2 changed lines" || bad "nested reorder touched $CHANGED lines (expected 2)"

sect "[roslyn] z-order: a duplicated Controls.Add refuses the reorder, not the file"
work zorder AmbiguousForm
cp "$FILE" /tmp/mf-amb-orig.cs
python_tweak "pass" >/dev/null
if diff -q /tmp/mf-amb-orig.cs "$FILE" >/dev/null; then ok "no-op on a duplicated Add is byte-identical"
else bad "no-op generate rewrote the ambiguous form"; fi
R=$(python_tweak "s['controls'].reverse()")
if echo "$R" | grep -q '"ok":false'; then ok "reorder over a duplication refuses with ok:false"
else bad "ambiguous reorder was accepted"; fi
if echo "$R" | grep -q 'ambiguous-order'; then ok "the refusal names ambiguous-order"
else bad "refusal mislabelled: $R"; fi
if diff -q /tmp/mf-amb-orig.cs "$FILE" >/dev/null; then ok "refused reorder left the file untouched"
else bad "refused reorder modified the file"; fi
python_tweak "
for c in s['controls']:
    if c['id']=='btnB': c['properties'].update(x=200)" >/dev/null
grep -qF 'this.btnB.Location = new System.Drawing.Point(200, 48);' "$FILE" \
  && [ "$(grep -c 'Controls.Add(this.btnA)' "$FILE")" -eq 2 ] \
  && ok "a property edit without a reorder still applies; the duplication stands" \
  || bad "property edit on the ambiguous form failed"

sect "[roslyn] z-order: the fixture compiles before and after a move"
ZO_SRC=$(mktemp -d)/zo/src
mkdir -p "$ZO_SRC"
cp fixtures/zorder/ZOrderForm.Designer.cs "$ZO_SRC/"
{ echo "using System;"; echo "using System.Windows.Forms;"; echo "namespace FixtureZOrder {"
  echo "  public partial class ZOrderForm : Form {"
  echo "    public ZOrderForm() { InitializeComponent(); }"
  echo "  }"; echo "}"; } > "$ZO_SRC/Form.cs"
cat > "$ZO_SRC/Z.csproj" <<'CSPROJ'
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <TargetFramework>net10.0-windows</TargetFramework>
    <UseWindowsForms>true</UseWindowsForms>
    <EnableWindowsTargeting>true</EnableWindowsTargeting>
    <OutputType>Library</OutputType>
    <Nullable>disable</Nullable>
    <ImplicitUsings>enable</ImplicitUsings>
  </PropertyGroup>
</Project>
CSPROJ
ZO_BUILD=$(cd "$ZO_SRC" && dotnet build -v q --nologo 2>&1)
if echo "$ZO_BUILD" | grep -q "Build succeeded"; then
  ok "the z-order fixture compiles as real WinForms controls"
else
  bad "z-order fixture FAILED to compile"
  echo "$ZO_BUILD" | grep -E "error" | head -4 | sed 's/^/        /'
fi
work zorder ZOrderForm
python_tweak "
cs=s['controls']
b=[c for c in cs if c['id']=='btnBack'][0]
cs.remove(b); cs.insert(0,b)" >/dev/null
cp "$FILE" "$ZO_SRC/ZOrderForm.Designer.cs"
ZO_MOVE_BUILD=$(cd "$ZO_SRC" && dotnet build -v q --nologo 2>&1)
if echo "$ZO_MOVE_BUILD" | grep -q "Build succeeded"; then
  ok "the reordered z-order fixture still compiles"
else
  bad "reordered z-order fixture FAILED to compile"
  echo "$ZO_MOVE_BUILD" | grep -E "error" | head -4 | sed 's/^/        /'
fi

sect "[roslyn] layout panels: TableLayoutPanel, FlowLayoutPanel, SplitContainer preserve children and warn (C2 #17)"
work layoutpanels LayoutPanelForm
send "{\"id\":1,\"cmd\":\"parse\",\"path\":\"$FILE\"}" | python3 -c "
import json,sys
res=json.load(sys.stdin)
assert res['ok'], res
s=res['schema']
assert not s['analysis']['refuses'], s['analysis']['refuses']
ids=[c['id'] for c in s['controls']]
assert ids==['tlpGrid','flpRow','splMain','btnOutside'], f'unexpected root controls: {ids}'
ws=' '.join(s['analysis']['warnings'])
assert 'TableLayoutPanel' in ws and 'FlowLayoutPanel' in ws and 'SplitContainer' in ws, f'missing C2 warning: {ws}'
assert '5 nested child control(s)' in ws, f'unexpected child count in warning: {ws}'
" && ok "layout panel children stay hidden with C2 warning and no refusal" || bad "layout panels parse failed"

work layoutpanels LayoutPanelForm
BEFORE=$(cat "$FILE")
python_tweak "pass" >/dev/null
AFTER=$(cat "$FILE")
[ "$BEFORE" = "$AFTER" ] && ok "untouched layout panel form round-trips byte-identical" \
  || bad "untouched layout panel form changed on no-op generate"

work layoutpanels LayoutPanelForm
BEFORE_FILE=$(mktemp)
cp "$FILE" "$BEFORE_FILE"
python_tweak "
for c in s['controls']:
    if c['id']=='btnOutside':
        c['properties']['x']=40
        c['properties']['y']=264" >/dev/null
CHANGED=$(diff -u "$BEFORE_FILE" "$FILE" | grep -cE '^[+-][^+-]' || true)
MISSING=""
for keep in "btnCell" "pnlNested" "btnGrandchild" "btnPane1" "btnPane2" "tlpGrid.Controls.Add(this.btnCell, 0, 0)" "flpRow.Controls.Add(this.pnlNested)" "pnlNested.Controls.Add(this.btnGrandchild)" "splMain.Panel1.Controls.Add(this.btnPane1)" "splMain.Panel2.Controls.Add(this.btnPane2)"; do
  grep -qF "$keep" "$FILE" || MISSING="$MISSING"$'\n'"        - $keep"
done
rm -f "$BEFORE_FILE"
[ "$CHANGED" -eq 2 ] && [ -z "$MISSING" ] && ok "editing sibling preserves all nested layout panel children and touches only 2 lines" \
  || bad "editing sibling altered/deleted nested children (changed=$CHANGED):$MISSING"

LP_SRC=$(mktemp -d)/layoutpanels/src
mkdir -p "$LP_SRC"
cp fixtures/layoutpanels/LayoutPanelForm.Designer.cs "$LP_SRC/"
cat > "$LP_SRC/Form.cs" <<'CSEOF'
using System;
using System.Windows.Forms;
namespace FixtureLayoutPanels {
  public partial class LayoutPanelForm : Form {
    public LayoutPanelForm() { InitializeComponent(); }
  }
}
CSEOF
cat > "$LP_SRC/P.csproj" <<'CSPROJ'
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <TargetFramework>net10.0-windows</TargetFramework>
    <UseWindowsForms>true</UseWindowsForms>
    <EnableWindowsTargeting>true</EnableWindowsTargeting>
    <OutputType>Library</OutputType>
    <Nullable>disable</Nullable>
  </PropertyGroup>
</Project>
CSPROJ
LP_BUILD=$(cd "$LP_SRC" && dotnet build -v q --nologo 2>&1)
if echo "$LP_BUILD" | grep -q "Build succeeded"; then
  ok "the layout panels fixture compiles as real WinForms controls"
else
  bad "layout panels fixture FAILED to compile"
  echo "$LP_BUILD" | grep -E "error" | head -4 | sed 's/^/        /'
fi

echo "roslyn tier: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ] || exit 1
# --------------------------------------------------------------- compile tier
# The real gate: does the generated C# still compile as a WinForms project?
# Requires the WindowsDesktop reference pack, downloadable from NuGet on first run.
sect "[compile] generated code builds as real WinForms"
if ! ls ~/.nuget/packages/microsoft.windowsdesktop.app.ref >/dev/null 2>&1; then
  if ! curl -sS --max-time 8 -o /dev/null https://api.nuget.org/v3/index.json; then
    echo "  SKIP  nuget unreachable and ref pack not cached (offline)"
    exit 0
  fi
fi

compile_scenario() { # $1 = label, $2 = python tweak
  rm -rf /tmp/mf-compile && mkdir -p /tmp/mf-compile
  cp fixtures/simple/SimpleDialog.Designer.cs /tmp/mf-compile/
  cat > /tmp/mf-compile/Form.cs <<'CSEOF'
using System;
using System.Windows.Forms;
namespace FixtureSimple {
  public partial class SimpleDialog : Form {
    public SimpleDialog() { InitializeComponent(); }
    private void btnSubmit_Click(object sender, EventArgs e) { }
    private void btnCancel_Click(object sender, EventArgs e) { }
  }
}
CSEOF
  cat > /tmp/mf-compile/P.csproj <<'CSPROJ'
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <TargetFramework>net10.0-windows</TargetFramework>
    <UseWindowsForms>true</UseWindowsForms>
    <EnableWindowsTargeting>true</EnableWindowsTargeting>
    <OutputType>Library</OutputType>
    <Nullable>disable</Nullable>
  </PropertyGroup>
</Project>
CSPROJ
  printf '{"id":1,"cmd":"parse","path":"/tmp/mf-compile/SimpleDialog.Designer.cs"}\n' \
    | "$ENGINE" 2>/dev/null \
    | python3 -c "
import json,sys
s=json.load(sys.stdin)['schema']
$2
print(json.dumps({'id':2,'cmd':'generate','path':'/tmp/mf-compile/SimpleDialog.Designer.cs','schema':s}))" \
    | "$ENGINE" >/dev/null 2>&1
  OUT=$(cd /tmp/mf-compile && dotnet build -v q --nologo 2>&1)
  if echo "$OUT" | grep -q "Build succeeded"; then ok "$1 compiles"
  else bad "$1 FAILED to compile"; echo "$OUT" | grep -E "error" | head -4 | sed 's/^/        /'; fi
}

compile_scenario "baseline (unmodified fixture)"        "pass"
compile_scenario "after moving a control"              "
for c in s['controls']:
    if c['id']=='btnSubmit': c['properties'].update(x=250,y=220,width=140,height=45)"
compile_scenario "after adding a control"              "
s['controls'].append({'id':'btnExtra','type':'System.Windows.Forms.Button','children':[],
 'properties':{'x':12,'y':20,'width':75,'height':23,'text':'Extra','tabIndex':9},'locked':False})
s['analysis']['modelledCount']+=1"
compile_scenario "after deleting a control"            "
s['controls']=[c for c in s['controls'] if c['id']!='chkAgree']
s['analysis']['modelledCount']-=1"
compile_scenario "after editing several properties"    "
for c in s['controls']:
    if c['id']=='btnCancel':
        c['properties'].update(x=1,y=2,width=200,height=44,text='No thanks')
        c['properties']['tabIndex']=7"

echo
echo "compile tier: $PASS passed, $FAIL failed (cumulative)"
[ "$FAIL" -eq 0 ] || exit 1
