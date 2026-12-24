import Foundation

/// 导出 Excel 用的最小 .xlsx 写入器：不依赖第三方库，自己拼 OOXML + ZIP（store 方式，不压缩）。
/// 只用 Foundation，命令行自检也能直接跑。
enum XLSXCell {
    case text(String)
    case number(Double)
    case blank
}

enum XLSXWriter {

    /// 生成 .xlsx 文件的 Data
    static func build(sheetName: String, rows: [[XLSXCell]]) -> Data {
        let files: [(String, Data)] = [
            ("[Content_Types].xml", Data(contentTypes.utf8)),
            ("_rels/.rels", Data(rootRels.utf8)),
            ("xl/workbook.xml", Data(workbook(sheetName: sheetName).utf8)),
            ("xl/_rels/workbook.xml.rels", Data(workbookRels.utf8)),
            ("xl/styles.xml", Data(styles.utf8)),
            ("xl/worksheets/sheet1.xml", Data(sheet(rows: rows).utf8)),
        ]
        return zip(files)
    }

    // MARK: - 工作表

    private static func sheet(rows: [[XLSXCell]]) -> String {
        var xml = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
        <sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>
        <cols>
        <col min="1" max="1" width="10" customWidth="1"/>
        <col min="2" max="2" width="14" customWidth="1"/>
        <col min="3" max="3" width="14" customWidth="1"/>
        <col min="4" max="4" width="10" customWidth="1"/>
        <col min="5" max="5" width="10" customWidth="1"/>
        <col min="6" max="6" width="34" customWidth="1"/>
        <col min="7" max="7" width="10" customWidth="1"/>
        <col min="8" max="8" width="34" customWidth="1"/>
        </cols>
        <sheetData>
        """
        for (rowIndex, cells) in rows.enumerated() {
            let r = rowIndex + 1
            xml += "<row r=\"\(r)\"" + (r == 1 ? " ht=\"20\" customHeight=\"1\"" : "") + ">"
            for (colIndex, cell) in cells.enumerated() {
                let ref = columnName(colIndex) + String(r)
                switch cell {
                case .blank:
                    continue
                case .number(let value):
                    let style = r == 1 ? " s=\"1\"" : ""
                    xml += "<c r=\"\(ref)\"\(style)><v>\(formatNumber(value))</v></c>"
                case .text(let value):
                    let style = r == 1 ? " s=\"1\"" : ""
                    xml += "<c r=\"\(ref)\"\(style) t=\"inlineStr\"><is><t xml:space=\"preserve\">\(escape(value))</t></is></c>"
                }
            }
            xml += "</row>"
        }
        xml += "</sheetData></worksheet>"
        return xml
    }

    private static func formatNumber(_ value: Double) -> String {
        if value == value.rounded() { return String(Int(value)) }
        return String(format: "%.1f", value)
    }

    private static func columnName(_ index: Int) -> String {
        var i = index + 1
        var out = ""
        while i > 0 {
            let r = (i - 1) % 26
            out = String(UnicodeScalar(65 + r)!) + out
            i = (i - 1) / 26
        }
        return out
    }

    private static func escape(_ text: String) -> String {
        // XML 1.0 不允许的控制字符会让整份工作簿解析失败（openpyxl/Excel 都打不开）
        let cleaned = String(text.unicodeScalars.map { scalar -> Character in
            let value = scalar.value
            let illegal = value < 0x20 && value != 0x09 && value != 0x0A && value != 0x0D
                || value == 0xFFFE || value == 0xFFFF
            return illegal ? "\u{FFFD}" : Character(scalar)
        })
        return cleaned
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    // MARK: - 固定部件

    private static let contentTypes = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
    <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
    <Default Extension="xml" ContentType="application/xml"/>
    <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
    <Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>
    <Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>
    </Types>
    """

    private static let rootRels = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
    <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>
    </Relationships>
    """

    private static func workbook(sheetName: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
        <sheets><sheet name="\(escape(sheetName))" sheetId="1" r:id="rId1"/></sheets>
        </workbook>
        """
    }

    private static let workbookRels = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
    <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>
    <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>
    </Relationships>
    """

    private static let styles = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
    <fonts count="2">
    <font><sz val="11"/><name val="PingFang SC"/></font>
    <font><b/><sz val="11"/><name val="PingFang SC"/></font>
    </fonts>
    <fills count="2">
    <fill><patternFill patternType="none"/></fill>
    <fill><patternFill patternType="gray125"/></fill>
    </fills>
    <borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>
    <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
    <cellXfs count="2">
    <xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>
    <xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/>
    </cellXfs>
    <cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>
    </styleSheet>
    """

    // MARK: - ZIP（store，不压缩）

    private static func zip(_ files: [(String, Data)]) -> Data {
        var out = Data()
        struct Entry {
            let name: Data
            let crc: UInt32
            let size: UInt32
            let offset: UInt32
        }
        var entries: [Entry] = []

        for (name, data) in files {
            let nameData = Data(name.utf8)
            let crc = crc32(data)
            let size = UInt32(data.count)
            let offset = UInt32(out.count)
            // local file header
            appendLE32(&out, 0x0403_4b50)
            appendLE16(&out, 20)            // version needed
            appendLE16(&out, 0)             // flags
            appendLE16(&out, 0)             // method: store
            appendLE16(&out, 0)             // mod time
            appendLE16(&out, 0x0021)        // mod date (1980-01-01)
            appendLE32(&out, crc)
            appendLE32(&out, size)
            appendLE32(&out, size)
            appendLE16(&out, UInt16(nameData.count))
            appendLE16(&out, 0)             // extra length
            out.append(nameData)
            out.append(data)
            entries.append(Entry(name: nameData, crc: crc, size: size, offset: offset))
        }

        let centralOffset = UInt32(out.count)
        for e in entries {
            appendLE32(&out, 0x0201_4b50)
            appendLE16(&out, 20)            // version made by
            appendLE16(&out, 20)            // version needed
            appendLE16(&out, 0)
            appendLE16(&out, 0)             // method: store
            appendLE16(&out, 0)
            appendLE16(&out, 0x0021)
            appendLE32(&out, e.crc)
            appendLE32(&out, e.size)
            appendLE32(&out, e.size)
            appendLE16(&out, UInt16(e.name.count))
            appendLE16(&out, 0)             // extra
            appendLE16(&out, 0)             // comment
            appendLE16(&out, 0)             // disk
            appendLE16(&out, 0)             // internal attrs
            appendLE32(&out, 0)             // external attrs
            appendLE32(&out, e.offset)
            out.append(e.name)
        }
        let centralSize = UInt32(out.count) - centralOffset

        appendLE32(&out, 0x0605_4b50)
        appendLE16(&out, 0)                 // disk number
        appendLE16(&out, 0)                 // central dir start disk
        appendLE16(&out, UInt16(entries.count))
        appendLE16(&out, UInt16(entries.count))
        appendLE32(&out, centralSize)
        appendLE32(&out, centralOffset)
        appendLE16(&out, 0)                 // comment length
        return out
    }

    private static func appendLE16(_ data: inout Data, _ value: UInt16) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
    }

    private static func appendLE32(_ data: inout Data, _ value: UInt32) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 24) & 0xFF))
    }

    private static let crcTable: [UInt32] = (0..<256).map { index in
        var c = UInt32(index)
        for _ in 0..<8 {
            c = (c & 1) != 0 ? (0xEDB8_8320 ^ (c >> 1)) : (c >> 1)
        }
        return c
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc = crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }
}
