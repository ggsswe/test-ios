#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
d=$(mktemp -d)
trap 'rm -rf "$d"' EXIT
xcrun swiftc -g -target "$(uname -m)-apple-macosx13.0" Document.swift Archive.swift Word.swift Tests/main.swift -o "$d/test"
"$d/test" "$d/check.docx" || { xcrun lldb --batch -o run -k bt -- "$d/test" "$d/check.docx"; exit 1; }
unzip -t "$d/check.docx"
unzip -p "$d/check.docx" word/document.xml > "$d/body.xml"
xmllint --noout "$d/body.xml"
grep -q '清页 &amp; &lt;测试&gt;' "$d/body.xml"
grep -q 'w:pageBreakBefore' "$d/body.xml"
grep -q '第二页 English' "$d/body.xml"
echo 'DOCX OK'
