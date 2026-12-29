import Foundation

// Minimal OPC package with uncompressed UTF-8 XML parts.
enum Word {
    static func make(_ pages: [String]) -> Data {
        let types = """
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>
        """
        let links = """
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>
        """
        var xml = #"<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>"#
        for (i, page) in pages.enumerated() {
            for (j, line) in page.split(omittingEmptySubsequences: false, whereSeparator: { $0.isNewline }).enumerated() {
                let safe = line.unicodeScalars.filter {
                    $0.value == 9 || ($0.value >= 32 && $0.value != 65534 && $0.value != 65535)
                }.map { String($0) }.joined().replacingOccurrences(of: "&", with: "&amp;")
                  .replacingOccurrences(of: "<", with: "&lt;")
                  .replacingOccurrences(of: ">", with: "&gt;")
                xml += "<w:p><w:pPr>"
                if i > 0 && j == 0 { xml += "<w:pageBreakBefore/>" }
                xml += #"<w:spacing w:after="60"/></w:pPr><w:r><w:rPr><w:rFonts w:eastAsia="宋体"/><w:sz w:val="24"/></w:rPr><w:t xml:space="preserve">"#
                xml += safe + "</w:t></w:r></w:p>"
            }
        }
        xml += #"<w:sectPr><w:pgSz w:w="11906" w:h="16838"/></w:sectPr></w:body></w:document>"#
        var file = Data(), directory = Data()
        let parts = [("[Content_Types].xml", types), ("_rels/.rels", links), ("word/document.xml", xml)]
        for (path, body) in parts {
            let name = Data(path.utf8), bytes = Data(body.utf8)
            var crc = UInt32.max
            for byte in bytes {
                crc ^= UInt32(byte)
                for _ in 0..<8 { crc = (crc >> 1) ^ ((crc & 1) == 1 ? 0xedb88320 : 0) }
            }
            var common = Data()
            for n: UInt16 in [20, 0, 0, 0, 33] { common.put(n) }
            common.put(~crc)
            common.put(UInt32(bytes.count))
            common.put(UInt32(bytes.count))
            common.put(UInt16(name.count))
            common.put(UInt16(0))
            directory.put(UInt32(0x02014b50))
            directory.put(UInt16(20))
            directory.append(common)
            directory.append(Data(count: 10))
            directory.put(UInt32(file.count))
            directory.append(name)
            file.put(UInt32(0x04034b50))
            file.append(common)
            file.append(name)
            file.append(bytes)
        }
        let start = UInt32(file.count)
        file.append(directory)
        file.put(UInt32(0x06054b50))
        file.put(UInt32(0))
        file.put(UInt16(parts.count))
        file.put(UInt16(parts.count))
        file.put(UInt32(directory.count))
        file.put(start)
        file.put(UInt16(0))
        return file
    }
}
private extension Data {
    mutating func put<T: FixedWidthInteger>(_ number: T) {
        var little = number.littleEndian
        Swift.withUnsafeBytes(of: &little) { append(contentsOf: $0) }
    }
}
