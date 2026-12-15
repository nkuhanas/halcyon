import Darwin
import DesktopCore
import Foundation
import Security

package struct Login: Equatable, Sendable {
    package let user: uid_t
    package let audit: SecuritySessionId
    package static func current() throws -> Self {
        var id: SecuritySessionId = 0
        var flags = SessionAttributeBits()
        var console = stat()
        let uid = geteuid()
        guard uid != 0, uid == getuid(), stat("/dev/console", &console) == 0, console.st_uid == uid,
            SessionGetInfo(callerSecuritySession, &id, &flags) == errSecSuccess,
            flags.contains(.sessionHasGraphicAccess), !flags.contains(.sessionIsRemote)
        else { throw Reason.unauthorized }
        return Self(user: uid, audit: id)
    }
}

// Code identity limits this private read profile to the exact same build in the same console login.
// No claim that the invoking human, shell or agent has an individually authenticated identity.
package struct PeerIdentity: Sendable {
    package let login: Login
    private let requirement: Data

    package init() throws {
        login = try Login.current()
        var current: SecCode?
        var code: SecStaticCode?
        var signing: CFDictionary?
        guard SecCodeCopySelf([], &current) == errSecSuccess, let current,
            SecCodeCheckValidity(current, [], nil) == errSecSuccess,
            SecCodeCopyStaticCode(current, [], &code) == errSecSuccess, let code,
            SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &signing)
                == errSecSuccess,
            let hash = (signing as? [String: Any])?[kSecCodeInfoUnique as String] as? Data, hash.count == 20
        else { throw Reason.unauthorized }
        let ruleText = "cdhash H\"" + hash.map { String(format: "%02x", $0) }.joined() + "\""
        var parsed: SecRequirement?
        var data: CFData?
        guard SecRequirementCreateWithString(ruleText as CFString, [], &parsed) == errSecSuccess,
            let parsed, SecRequirementCopyData(parsed, [], &data) == errSecSuccess, let data
        else {
            throw Reason.unauthorized
        }
        // Store only immutable requirement bytes across execution lanes. Every peer still
        // gets a dynamic validity check against a fresh audit token.
        requirement = data as Data
    }
    @discardableResult package func check(_ fd: Int32, expectedParent: pid_t? = nil) throws -> PrincipalID {
        var token = audit_token_t()
        var size = socklen_t(MemoryLayout.size(ofValue: token))
        var uid = uid_t.max
        var gid = gid_t.max
        guard getpeereid(fd, &uid, &gid) == 0, uid == login.user,
            getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &size) == 0,
            size == MemoryLayout.size(ofValue: token),
            audit_token_to_euid(token) == login.user,
            audit_token_to_asid(token) == login.audit,
            expectedParent == nil || (expectedParent! > 1 && audit_token_to_pid(token) == expectedParent!)
        else { throw Reason.unauthorized }
        var code: SecCode?
        var rule: SecRequirement?
        let data = withUnsafeBytes(of: &token) { Data($0) }
        let attributes = [kSecGuestAttributeAudit as String: data] as CFDictionary
        guard SecRequirementCreateWithData(requirement as CFData, [], &rule) == errSecSuccess, let rule,
            SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code,
            SecCodeCheckValidity(code, [], rule) == errSecSuccess,
            try Login.current() == login
        else { throw Reason.unauthorized }
        // A server-derived scheduling principal, never a delegated identity or a client field.
        return PrincipalID("peer.\(audit_token_to_pid(token)).\(audit_token_to_pidversion(token))")
    }
}
