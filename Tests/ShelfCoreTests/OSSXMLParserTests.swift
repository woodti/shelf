import Foundation
import Testing
@testable import ShelfCore

@Suite("OSSXMLParser Tests")
struct OSSXMLParserTests {
    @Test("Parses ListObjectsV2 folders, files, pagination, and skips placeholder dirs")
    func parseListObjectsV2() {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <ListBucketResult>
          <Name>demo-bucket</Name>
          <Prefix>blog/</Prefix>
          <IsTruncated>true</IsTruncated>
          <NextContinuationToken>token-abc-123</NextContinuationToken>
          <Contents>
            <Key>blog/</Key>
            <Size>0</Size>
          </Contents>
          <Contents>
            <Key>blog/hero.avif</Key>
            <LastModified>2026-12-10T08:30:00.000Z</LastModified>
            <ETag>"etag-hero"</ETag>
            <Size>52400</Size>
            <StorageClass>Standard</StorageClass>
          </Contents>
          <Contents>
            <Key>blog/older.png</Key>
            <LastModified>2026-12-01T08:30:00Z</LastModified>
            <ETag>"etag-older"</ETag>
            <Size>120000</Size>
          </Contents>
          <CommonPrefixes>
            <Prefix>blog/2026/</Prefix>
          </CommonPrefixes>
          <CommonPrefixes>
            <Prefix>blog/2025/</Prefix>
          </CommonPrefixes>
        </ListBucketResult>
        """

        let result = OSSXMLParser.parseListObjectsV2(data: Data(xml.utf8), requestedPrefix: "blog/")
        #expect(result.isTruncated == true)
        #expect(result.nextContinuationToken == "token-abc-123")
        #expect(result.folders.map(\.key) == ["blog/2025/", "blog/2026/"])
        #expect(result.objects.count == 2)
        #expect(result.objects[0].key == "blog/hero.avif")
        #expect(result.objects[0].eTag == "etag-hero")
        #expect(result.objects[0].size == 52400)
        #expect(result.objects[1].key == "blog/older.png")
    }

    @Test("Parses OSS XML Error response")
    func parseError() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <Error>
          <Code>SignatureDoesNotMatch</Code>
          <Message>The request signature we calculated does not match.</Message>
          <RequestId>657A1234567890</RequestId>
          <HostId>demo.oss-cn-hangzhou.aliyuncs.com</HostId>
        </Error>
        """
        let err = try #require(OSSXMLParser.parseError(data: Data(xml.utf8)))
        #expect(err.code == "SignatureDoesNotMatch")
        #expect(err.requestID == "657A1234567890")
    }

    @Test("Builds XML payload for batch delete with proper escaping")
    func buildBatchDeleteXML() {
        let data = OSSXMLParser.buildDeleteMultipleXML(keys: ["blog/a&b.png", "site/<hero>.jpg"])
        let str = String(data: data, encoding: .utf8) ?? ""
        #expect(str.contains("<Key>blog/a&amp;b.png</Key>"))
        #expect(str.contains("<Key>site/&lt;hero&gt;.jpg</Key>"))
    }
}
