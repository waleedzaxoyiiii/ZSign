import Foundation
import Security

struct InspectedCertificate: Sendable {
    let details: SigningCertificateDetails
    let certificateData: Data
}

enum CertificateInspector {
    static func inspect(p12URL: URL, password: String) throws -> InspectedCertificate {
        let data = try Data(contentsOf: p12URL)
        let options = [kSecImportExportPassphrase as String: password] as CFDictionary
        var imported: CFArray?
        let status = SecPKCS12Import(data as CFData, options, &imported)
        guard status == errSecSuccess else { throw CertificateInspectionError.importFailed(status) }
        guard let items = imported as? [[String: Any]],
              let identityValue = items.first?[kSecImportItemIdentity as String],
              CFGetTypeID(identityValue as CFTypeRef) == SecIdentityGetTypeID() else {
            throw CertificateInspectionError.identityMissing
        }
        let identity = unsafeBitCast(identityValue, to: SecIdentity.self)
        var certificate: SecCertificate?
        let certificateStatus = SecIdentityCopyCertificate(identity, &certificate)
        guard certificateStatus == errSecSuccess, let certificate else {
            throw CertificateInspectionError.certificateExtractionFailed(certificateStatus)
        }
        let subject = SecCertificateCopySubjectSummary(certificate) as String? ?? "Signing certificate"
        let certificateData = SecCertificateCopyData(certificate) as Data
        let (validFrom, expiresAt) = validityDates(in: certificateData)
        return InspectedCertificate(
            details: SigningCertificateDetails(subject: subject, validFrom: validFrom, expiresAt: expiresAt),
            certificateData: certificateData
        )
    }

    private static func validityDates(in certificate: Data) -> (Date?, Date?) {
        guard let outer = readNode(in: certificate, at: 0), outer.tag == 0x30,
              let tbs = readNode(in: certificate, at: outer.content.lowerBound), tbs.tag == 0x30 else { return (nil, nil) }
        var nodes: [DERNode] = []
        var cursor = tbs.content.lowerBound
        while cursor < tbs.content.upperBound, let node = readNode(in: certificate, at: cursor), node.next <= tbs.content.upperBound {
            nodes.append(node)
            cursor = node.next
        }
        let firstField = nodes.first?.tag == 0xA0 ? 1 : 0
        let validityIndex = firstField + 3
        guard nodes.indices.contains(validityIndex), nodes[validityIndex].tag == 0x30 else { return (nil, nil) }
        let validity = nodes[validityIndex]
        guard let before = readNode(in: certificate, at: validity.content.lowerBound),
              let after = readNode(in: certificate, at: before.next) else { return (nil, nil) }
        return (parseASN1Date(certificate, node: before), parseASN1Date(certificate, node: after))
    }

    private struct DERNode {
        let tag: UInt8
        let content: Range<Int>
        let next: Int
    }

    private static func readNode(in data: Data, at offset: Int) -> DERNode? {
        guard offset >= 0, offset + 2 <= data.count else { return nil }
        let tag = data[offset]
        let firstLength = Int(data[offset + 1])
        var contentStart = offset + 2
        var length = 0
        if firstLength & 0x80 == 0 {
            length = firstLength
        } else {
            let lengthBytes = firstLength & 0x7F
            guard lengthBytes > 0, lengthBytes <= 4, contentStart + lengthBytes <= data.count else { return nil }
            for index in 0..<lengthBytes {
                length = (length << 8) | Int(data[contentStart + index])
            }
            contentStart += lengthBytes
        }
        guard length >= 0, contentStart + length <= data.count else { return nil }
        return DERNode(tag: tag, content: contentStart..<(contentStart + length), next: contentStart + length)
    }

    private static func parseASN1Date(_ data: Data, node: DERNode) -> Date? {
        guard node.tag == 0x17 || node.tag == 0x18,
              let raw = String(data: data.subdata(in: node.content), encoding: .ascii) else { return nil }
        let format: String
        let value: String
        if node.tag == 0x17, raw.count >= 13 {
            let yearText = String(raw.prefix(2))
            guard let year = Int(yearText) else { return nil }
            value = (year >= 50 ? "19" : "20") + raw
            format = "yyyyMMddHHmmss'Z'"
        } else if node.tag == 0x18, raw.count >= 15 {
            value = raw
            format = "yyyyMMddHHmmss'Z'"
        } else {
            return nil
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = format
        return formatter.date(from: value)
    }
}

enum CertificateInspectionError: LocalizedError {
    case importFailed(OSStatus)
    case identityMissing
    case certificateExtractionFailed(OSStatus)

    var errorDescription: String? {
        switch self {
        case .importFailed(let status):
            "iOS Security could not inspect this P12 (status \(status)). This does not prove the password is wrong; ZSign will still try to sign with it."
        case .identityMissing:
            "iOS Security opened the P12 but did not find a signing identity. ZSign will still try to sign with it."
        case .certificateExtractionFailed(let status):
            "iOS Security could not read the certificate from this P12 (status \(status)). ZSign will still try to sign with it."
        }
    }
}
