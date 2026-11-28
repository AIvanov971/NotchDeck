import Foundation
import ApplicationServices
import Security

/// What macOS reports about this copy of NotchDeck: its signature and its Accessibility status.
/// Used by `--diagnose-permissions` and handy in bug reports.
enum PermissionDiagnostics {
    static func report() -> String {
        var lines: [String] = []
        lines.append("bundlePath=\(Bundle.main.bundlePath)")
        lines.append("version=\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?")")
        lines.append("accessibilityTrusted=\(AXIsProcessTrusted())")
        lines.append("designatedRequirement=\(designatedRequirement() ?? "unknown")")
        lines.append("signedBy=\(signingAuthority() ?? "ad hoc / unsigned")")
        return lines.joined(separator: "\n") + "\n"
    }

    private static func selfCode() -> SecCode? {
        var code: SecCode?
        return SecCodeCopySelf([], &code) == errSecSuccess ? code : nil
    }

    private static func selfStaticCode() -> SecStaticCode? {
        guard let code = selfCode() else { return nil }
        var staticCode: SecStaticCode?
        return SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess ? staticCode : nil
    }

    static func designatedRequirement() -> String? {
        guard let code = selfStaticCode() else { return nil }
        var requirement: SecRequirement?
        guard SecCodeCopyDesignatedRequirement(code, [], &requirement) == errSecSuccess, let requirement else { return nil }
        var text: CFString?
        guard SecRequirementCopyString(requirement, [], &text) == errSecSuccess else { return nil }
        return text as String?
    }

    static func signingAuthority() -> String? {
        guard let staticCode = selfStaticCode() else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any],
              let certs = dict[kSecCodeInfoCertificates as String] as? [SecCertificate],
              let leaf = certs.first else { return nil }
        return SecCertificateCopySubjectSummary(leaf) as String?
    }
}
