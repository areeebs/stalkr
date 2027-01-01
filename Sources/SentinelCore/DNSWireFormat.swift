import Foundation

/// Minimal parser for the one thing we need out of a raw DNS query packet:
/// the QNAME in the question section. DNS packet layout: 12-byte header,
/// then QNAME as length-prefixed labels terminated by a zero byte, then
/// 2-byte QTYPE + 2-byte QCLASS.
public enum DNSWireFormat {
    public static func parseQueryName(_ data: Data) -> String? {
        guard data.count > 12 else { return nil }
        var offset = 12
        var labels: [String] = []
        let bytes = [UInt8](data)

        while offset < bytes.count {
            let length = Int(bytes[offset])
            if length == 0 {
                offset += 1
                break
            }
            // Top two bits set would mean a compression pointer — not valid
            // in a question's QNAME on the way in, so treat as malformed.
            guard length & 0xC0 == 0 else { return nil }
            offset += 1
            guard offset + length <= bytes.count else { return nil }
            let labelBytes = bytes[offset..<(offset + length)]
            guard let label = String(bytes: labelBytes, encoding: .utf8) else { return nil }
            labels.append(label)
            offset += length
        }

        guard !labels.isEmpty else { return nil }
        return labels.joined(separator: ".")
    }
}
