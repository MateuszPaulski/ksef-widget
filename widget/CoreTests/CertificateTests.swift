import CryptoKit
import Security
import XCTest
@testable import KsefCore

final class CertificateTests: XCTestCase {
    func testIssuerAndSerialMatchNode() throws {
        for name in XadesVector.names {
            let vector = try XadesVector.load(name)
            let certificate = try Certificate(pem: vector.certificatePem)
            XCTAssertEqual(certificate.issuerName, vector.issuer, name)
            XCTAssertEqual(certificate.serialNumber, vector.serial, name)
        }
    }

    func testDerAndPublicKey() throws {
        let vector = try XadesVector.load("xades-rsa")
        let certificate = try Certificate(pem: vector.certificatePem)
        XCTAssertEqual(certificate.der, Data(try XCTUnwrap(pemBody(vector.certificatePem, label: "CERTIFICATE"))))
        XCTAssertNotNil(SecKeyCopyExternalRepresentation(certificate.publicKey, nil))
    }

    func testRejectsNonCertificate() {
        XCTAssertThrowsError(try Certificate(pem: "x")) {
            XCTAssertEqual(
                $0 as? KsefError,
                KsefError(message: "Nie można odczytać certyfikatu: oczekiwano -----BEGIN CERTIFICATE-----")
            )
        }
    }

    private func millis(_ date: Date?) -> Int64? { date.map(KsefTime.millis) }

    func testNotAfterOfTheFrozenCertificates() throws {
        for name in XadesVector.names {
            let certificate = try Certificate(pem: try XadesVector.load(name).certificatePem)
            XCTAssertEqual(millis(certificate.notAfter), millis(instant("2026-12-26T18:29:26Z")), name)
        }
    }

    func testNotAfterInGeneralizedTime() throws {
        let dir = try temporaryDirectory()
        let files = try TestCredentials.make(nip: randomNip(), keyType: .ec, days: 9000, in: dir)
        let certificate = try Certificate(pem: try String(contentsOf: files.certificateURL, encoding: .utf8))
        let notAfter = try XCTUnwrap(certificate.notAfter)
        XCTAssertLessThan(abs(notAfter.timeIntervalSince(Date().addingTimeInterval(9000 * 86_400))), 3600)
        XCTAssertGreaterThanOrEqual(KsefTime.iso(notAfter), "2050")
    }

    func testDerTimeRules() {
        let cases: [(UInt8, String, String?)] = [
            (0x17, "261226182926Z", "2026-12-26T18:29:26Z"),
            (0x17, "491231235959Z", "2049-12-31T23:59:59Z"),
            (0x17, "500101000000Z", "1950-01-01T00:00:00Z"),
            (0x18, "20511231235959Z", "2051-12-31T23:59:59Z"),
            (0x17, "2612261829Z", nil),
            (0x17, "261226182926", nil),
            (0x18, "261226182926Z", nil),
            (0x04, "261226182926Z", nil),
            (0x17, "261332000000Z", nil),
        ]
        for (tag, body, expected) in cases {
            XCTAssertEqual(
                millis(derTime(tag: tag, body: Array(body.utf8))),
                expected.map { KsefTime.millis(instant($0)) },
                "\(tag) \(body)"
            )
        }
    }

    func testFingerprintIsTheSha256OfTheDer() throws {
        let certificate = try Certificate(pem: try XadesVector.load("xades-rsa").certificatePem)
        XCTAssertEqual(certificate.fingerprint, SHA256.hash(data: certificate.der).map { String(format: "%02x", $0) }.joined())
        XCTAssertEqual(certificate.fingerprint.count, 64)
    }
}
