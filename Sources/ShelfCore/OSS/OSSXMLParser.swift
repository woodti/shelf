import Foundation

public struct OSSServerErrorInfo: Sendable, Equatable {
    public let code: String
    public let message: String
    public let requestID: String
    public let hostID: String
}

/// 阿里云 OSS XML 响应解析器（ListObjectsV2 / Error / DeleteResult）。
public enum OSSXMLParser {
    public static func parseListObjectsV2(data: Data, requestedPrefix: String) -> CloudListResult {
        let delegate = ListObjectsDelegate(requestedPrefix: requestedPrefix)
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.buildResult()
    }

    public static func parseError(data: Data) -> OSSServerErrorInfo? {
        let delegate = ErrorDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse(), !delegate.code.isEmpty || !delegate.message.isEmpty else {
            return nil
        }
        return OSSServerErrorInfo(
            code: delegate.code,
            message: delegate.message,
            requestID: delegate.requestID,
            hostID: delegate.hostID
        )
    }

    public static func buildDeleteMultipleXML(keys: [String]) -> Data {
        var lines = [
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?>",
            "<Delete>",
            "  <Quiet>true</Quiet>",
        ]
        for key in keys {
            let escaped = escapeXML(key)
            lines.append("  <Object><Key>\(escaped)</Key></Object>")
        }
        lines.append("</Delete>")
        return Data(lines.joined(separator: "\n").utf8)
    }

    private static func escapeXML(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }
}

private final class ListObjectsDelegate: NSObject, XMLParserDelegate {
    private let requestedPrefix: String
    private var currentElement = ""
    private var currentText = ""
    private var inContents = false
    private var inCommonPrefixes = false

    private var currentKey = ""
    private var currentSize = 0
    private var currentLastModified: Date?
    private var currentETag: String?
    private var currentStorageClass: String?

    private var folders: [CloudObjectItem] = []
    private var objects: [CloudObjectItem] = []
    private var isTruncated = false
    private var nextContinuationToken: String?

    private let isoStyleWithFractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private let isoStyleStandard = Date.ISO8601FormatStyle(includingFractionalSeconds: false)

    init(requestedPrefix: String) {
        self.requestedPrefix = requestedPrefix
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        currentElement = elementName
        currentText = ""
        if elementName == "Contents" {
            inContents = true
            currentKey = ""
            currentSize = 0
            currentLastModified = nil
            currentETag = nil
            currentStorageClass = nil
        } else if elementName == "CommonPrefixes" {
            inCommonPrefixes = true
            currentKey = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        currentText += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)

        if inContents {
            switch elementName {
            case "Key":
                currentKey = trimmed
            case "Size":
                currentSize = Int(trimmed) ?? 0
            case "LastModified":
                currentLastModified = (try? isoStyleWithFractional.parse(trimmed))
                    ?? (try? isoStyleStandard.parse(trimmed))
            case "ETag":
                currentETag = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            case "StorageClass":
                currentStorageClass = trimmed
            case "Contents":
                inContents = false
                // 跳过目录本身对应的占位 0 字节对象
                if !currentKey.isEmpty && currentKey != requestedPrefix && !currentKey.hasSuffix("/") {
                    objects.append(CloudObjectItem(
                        key: currentKey,
                        isFolder: false,
                        size: currentSize,
                        lastModified: currentLastModified,
                        eTag: currentETag,
                        storageClass: currentStorageClass
                    ))
                }
            default:
                break
            }
        } else if inCommonPrefixes {
            switch elementName {
            case "Prefix":
                currentKey = trimmed
            case "CommonPrefixes":
                inCommonPrefixes = false
                if !currentKey.isEmpty && currentKey != requestedPrefix {
                    folders.append(CloudObjectItem(key: currentKey, isFolder: true))
                }
            default:
                break
            }
        } else {
            switch elementName {
            case "IsTruncated":
                isTruncated = (trimmed.lowercased() == "true")
            case "NextContinuationToken":
                nextContinuationToken = trimmed.isEmpty ? nil : trimmed
            default:
                break
            }
        }

        currentText = ""
    }

    func buildResult() -> CloudListResult {
        CloudListResult(
            prefix: requestedPrefix,
            folders: folders.sorted { $0.key < $1.key },
            objects: objects.sorted { ($0.lastModified ?? .distantPast) > ($1.lastModified ?? .distantPast) },
            isTruncated: isTruncated,
            nextContinuationToken: nextContinuationToken
        )
    }
}

private final class ErrorDelegate: NSObject, XMLParserDelegate {
    var code = ""
    var message = ""
    var requestID = ""
    var hostID = ""
    private var currentText = ""

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        currentText = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        currentText += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
        switch elementName {
        case "Code": code = trimmed
        case "Message": message = trimmed
        case "RequestId": requestID = trimmed
        case "HostId": hostID = trimmed
        default: break
        }
        currentText = ""
    }
}
