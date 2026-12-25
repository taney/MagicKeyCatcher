import Foundation

enum PassCaptureParser {
    static func parseDetectionJSON(_ raw: String) -> DetectedParty? {
        guard let data = raw.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let listed = parsePassArray(json["passes"])
        let visible = parseVisiblePartyText(json["pageText"] as? String ?? "")
        let passes = merge([listed, visible])
        let loginPage = bool(json["loginPage"]) || bool(json["loginRequired"])
        let signedIn = (!loginPage && bool(json["signedIn"])) || !passes.isEmpty
        return DetectedParty(
            signedIn: signedIn,
            loginRequired: loginPage && !signedIn,
            passes: passes,
            pageURL: json["pageURL"] as? String ?? ""
        )
    }

    static func parseVisiblePartyText(_ text: String) -> [MagicKeyPass] {
        let lines = text
            .replacingOccurrences(of: "\r", with: "")
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !isIgnoredPartyLine($0) }

        var found: [MagicKeyPass] = []
        var seen = Set<String>()
        for (index, line) in lines.enumerated() {
            guard let name = guestNameLine(line) else { continue }
            let window = lines[index..<min(index + 4, lines.count)].joined(separator: "\n")
            guard let pass = passLine(in: window) else { continue }
            let visualId = "pass-\(pass.suffix)"
            guard seen.insert(visualId).inserted else { continue }
            found.append(
                MagicKeyPass(
                    visualId: visualId,
                    sku: "",
                    displayName: name,
                    passType: pass.type,
                    isSelected: true
                )
            )
        }
        if !found.isEmpty { return found }

        let collapsed = stripPartyChrome(text)
        let pattern = #"([A-Z][A-Za-z'.-]+(?: [A-Z][A-Za-z'.-]+)+)\s+(?:Age\s+\S+\s+)?((?:Imagine|Enchant|Believe|Inspire|Dream|Magic) Key(?: Pass)?)\s*\((\d{4,})\)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let range = NSRange(collapsed.startIndex..<collapsed.endIndex, in: collapsed)
        for match in regex.matches(in: collapsed, range: range) {
            guard match.numberOfRanges > 3,
                  let nameRange = Range(match.range(at: 1), in: collapsed),
                  let typeRange = Range(match.range(at: 2), in: collapsed),
                  let idRange = Range(match.range(at: 3), in: collapsed) else { continue }
            let name = String(collapsed[nameRange])
            guard guestNameLine(name) != nil else { continue }
            let visualId = "pass-\(collapsed[idRange])"
            guard seen.insert(visualId).inserted else { continue }
            found.append(
                MagicKeyPass(
                    visualId: visualId,
                    sku: "",
                    displayName: name,
                    passType: String(collapsed[typeRange]),
                    isSelected: true
                )
            )
        }
        return found
    }

    private static func isIgnoredPartyLine(_ line: String) -> Bool {
        let lowered = line.lowercased()
        if ["create your party", "magic key pass", "select party", "party members"].contains(lowered) {
            return true
        }
        if lowered.contains("reservations available") { return true }
        if lowered.range(of: #"^age\b"#, options: .regularExpression) != nil { return true }
        return false
    }

    private static func guestNameLine(_ line: String) -> String? {
        let cleaned = stripPartyChrome(line)
        guard cleaned.range(of: #"^[A-Z][A-Za-z'.-]+(?: [A-Z][A-Za-z'.-]+)+$"#, options: .regularExpression) != nil else {
            return nil
        }
        let lowered = cleaned.lowercased()
        if lowered.contains("key pass") || lowered.contains("reservations available") || lowered == "create your party" {
            return nil
        }
        return cleaned
    }

    private static func passLine(in text: String) -> (type: String, suffix: String)? {
        let pattern = #"((?:Imagine|Enchant|Believe|Inspire|Dream|Magic) Key(?: Pass)?)\s*\((\d{4,})\)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges > 2,
              let typeRange = Range(match.range(at: 1), in: text),
              let idRange = Range(match.range(at: 2), in: text) else { return nil }
        return (String(text[typeRange]), String(text[idRange]))
    }

    private static func stripPartyChrome(_ text: String) -> String {
        var cleaned = text
        let phrases = [
            "Create Your Party",
            "Magic Key Pass",
            "2 of 2 Reservations Available",
            "Reservations Available"
        ]
        for phrase in phrases {
            cleaned = cleaned.replacingOccurrences(of: phrase, with: " ", options: [.caseInsensitive])
        }
        return cleaned.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func sessionIsExpired(loginPageVisible: Bool, webViewShowsSignedInParty: Bool, httpStatus: Int?) -> Bool {
        if webViewShowsSignedInParty { return false }
        if loginPageVisible { return true }
        _ = httpStatus
        return false
    }

    static func parseAPIJSON(_ raw: String) -> [MagicKeyPass] {
        guard let data = raw.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) else {
            return []
        }
        return parseAPIObject(object)
    }

    static func parsePassMessage(_ json: [String: Any]) -> [MagicKeyPass] {
        parsePassArray(json["passes"])
    }

    static func parseAPIObject(_ object: Any) -> [MagicKeyPass] {
        var found: [MagicKeyPass] = []
        var seen = Set<String>()
        walk(object) { dict in
            guard let pass = pass(from: dict) else { return }
            if seen.insert(pass.visualId).inserted {
                found.append(pass)
            }
        }
        return found
    }

    /// Offline parser for Create Your Party markup, including Shadow DOM hosts such as `com-checkbox`.
    static func parsePartyHTML(_ html: String) -> [MagicKeyPass] {
        var found: [MagicKeyPass] = []
        var seen = Set<String>()

        let elementPattern = #"<(com-checkbox|label|li|article|div)([^>]*(?:data-visual-id|data-visualid|visualid|data-entitlement-id)=["']([^"']+)["'][^>]*)>(.*?)</\1>"#
        if let regex = try? NSRegularExpression(pattern: elementPattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) {
            let range = NSRange(html.startIndex..<html.endIndex, in: html)
            for match in regex.matches(in: html, range: range) {
                guard match.numberOfRanges > 4,
                      let idRange = Range(match.range(at: 3), in: html),
                      let attrsRange = Range(match.range(at: 2), in: html),
                      let bodyRange = Range(match.range(at: 4), in: html) else { continue }
                let visualId = String(html[idRange])
                guard seen.insert(visualId).inserted else { continue }
                let attrs = String(html[attrsRange])
                let body = String(html[bodyRange])
                found.append(
                    MagicKeyPass(
                        visualId: visualId,
                        sku: firstMatch(#"data-sku=["']([^"']+)["']"#, in: attrs) ?? "",
                        displayName: guestName(from: body) ?? "Magic Key Pass",
                        passType: passType(from: body),
                        isSelected: true
                    )
                )
            }
        }

        if found.isEmpty {
            found = parseVisiblePartyText(html.replacingOccurrences(of: #"<[^>]+>"#, with: "\n", options: .regularExpression))
        }

        if found.isEmpty {
            let names = guestNames(from: html)
            for (index, name) in names.enumerated() {
                let visualId = "party-\(index + 1)-\(slug(name))"
                found.append(
                    MagicKeyPass(
                        visualId: visualId,
                        sku: "",
                        displayName: name,
                        passType: passType(from: html),
                        isSelected: true
                    )
                )
            }
        }
        return found
    }

    static func merge(_ groups: [[MagicKeyPass]]) -> [MagicKeyPass] {
        var map: [String: MagicKeyPass] = [:]
        var order: [String] = []
        for pass in groups.flatMap({ $0 }) {
            if var existing = map[pass.visualId] {
                if existing.sku.isEmpty { existing.sku = pass.sku }
                if existing.displayName.isEmpty || existing.displayName == "Magic Key Pass" {
                    existing.displayName = pass.displayName
                }
                if existing.passType.isEmpty { existing.passType = pass.passType }
                map[pass.visualId] = existing
            } else {
                map[pass.visualId] = pass
                order.append(pass.visualId)
            }
        }
        return deduplicated(order.compactMap { map[$0] })
    }

    /// Collapses the same Magic Key pass when one capture used Disney's real
    /// visual ID (product type slug, e.g. `imagine-key-pass`) and another used
    /// the visible-text placeholder `pass-<digits>` or `party-<n>-<name>`.
    static func deduplicated(_ passes: [MagicKeyPass]) -> [MagicKeyPass] {
        var kept: [MagicKeyPass] = []
        for pass in passes {
            if let index = kept.firstIndex(where: { representsSamePass($0, pass) }) {
                kept[index] = combine(kept[index], pass)
            } else {
                kept.append(pass)
            }
        }
        return kept
    }

    static func isSyntheticVisualId(_ visualId: String) -> Bool {
        visualId.range(of: #"^pass-\d{4,}$"#, options: .regularExpression) != nil
            || visualId.range(of: #"^party-\d+-"#, options: .regularExpression) != nil
    }

    private static func representsSamePass(_ lhs: MagicKeyPass, _ rhs: MagicKeyPass) -> Bool {
        if lhs.visualId == rhs.visualId { return true }
        let leftSynthetic = isSyntheticVisualId(lhs.visualId)
        let rightSynthetic = isSyntheticVisualId(rhs.visualId)
        // Two real Disney IDs are different passes even if the guest name matches.
        guard leftSynthetic || rightSynthetic else { return false }

        if leftSynthetic != rightSynthetic {
            let synthetic = leftSynthetic ? lhs : rhs
            let real = leftSynthetic ? rhs : lhs
            if let suffix = visibleSuffix(synthetic.visualId), real.visualId.hasSuffix(suffix) {
                return namesCompatible(lhs.displayName, rhs.displayName)
            }
        }
        return namesMatch(lhs.displayName, rhs.displayName) && passTypesCompatible(lhs.passType, rhs.passType)
    }

    private static func visibleSuffix(_ visualId: String) -> String? {
        guard visualId.hasPrefix("pass-") else { return nil }
        let suffix = String(visualId.dropFirst(5))
        return suffix.count >= 4 && suffix.allSatisfy(\.isNumber) ? suffix : nil
    }

    private static func namesMatch(_ lhs: String, _ rhs: String) -> Bool {
        let left = normalizedName(lhs)
        let right = normalizedName(rhs)
        guard !left.isEmpty, !right.isEmpty, !isGenericName(left), !isGenericName(right) else { return false }
        return left == right
    }

    private static func namesCompatible(_ lhs: String, _ rhs: String) -> Bool {
        let left = normalizedName(lhs)
        let right = normalizedName(rhs)
        if left.isEmpty || right.isEmpty || isGenericName(left) || isGenericName(right) { return true }
        return left == right
    }

    private static func normalizedName(_ name: String) -> String {
        name.lowercased().replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isGenericName(_ name: String) -> Bool {
        ["magic key pass", "magic key", "imagine key pass", "imagine key"].contains(name)
    }

    private static func passTypesCompatible(_ lhs: String, _ rhs: String) -> Bool {
        let left = normalizedPassType(lhs)
        let right = normalizedPassType(rhs)
        if left.isEmpty || right.isEmpty { return true }
        return left == right
    }

    static func normalizedPassType(_ value: String) -> String {
        value.lowercased()
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func combine(_ existing: MagicKeyPass, _ incoming: MagicKeyPass) -> MagicKeyPass {
        let existingSynthetic = isSyntheticVisualId(existing.visualId)
        let incomingSynthetic = isSyntheticVisualId(incoming.visualId)
        var preferred = existing
        var other = incoming
        if existingSynthetic && !incomingSynthetic {
            preferred = incoming
            other = existing
        }
        if preferred.sku.isEmpty { preferred.sku = other.sku }
        if preferred.displayName.isEmpty || isGenericName(normalizedName(preferred.displayName)) {
            if !other.displayName.isEmpty { preferred.displayName = other.displayName }
        }
        preferred.passType = preferredPassType(preferred.passType, other.passType)
        preferred.isSelected = existing.isSelected || incoming.isSelected
        return preferred
    }

    private static func preferredPassType(_ lhs: String, _ rhs: String) -> String {
        if lhs.isEmpty { return rhs }
        if rhs.isEmpty { return lhs }
        let leftSlug = lhs.contains("-") && lhs == lhs.lowercased()
        let rightSlug = rhs.contains("-") && rhs == rhs.lowercased()
        if leftSlug && !rightSlug { return rhs }
        return lhs
    }

    static func cookieIndicatesSignedIn(_ cookies: [(name: String, domain: String, value: String)]) -> Bool {
        let authNames: Set<String> = [
            "pep_oauth_token",
            "pep_oauth_refresh_token",
            "AUTH_TOKEN",
            "access_token",
            "TPR-DLR-LB"
        ]
        return cookies.contains { cookie in
            cookie.domain.contains("disney") && authNames.contains(cookie.name) && !cookie.value.isEmpty
        }
    }

    private static func pass(from dict: [String: Any]) -> MagicKeyPass? {
        let visualId = string(dict["visualId"])
            ?? string(dict["visualID"])
            ?? string(dict["entitlementId"])
            ?? string(dict["passId"])
            ?? string(dict["ticketVisualId"])
            ?? string(dict["barcode"])
            ?? string(dict["ticketNumber"])
            ?? string(dict["passNumber"])
        guard let visualId, visualId.count >= 4 else { return nil }

        let name = string(dict["guestName"])
            ?? string(dict["passholderName"])
            ?? string(dict["displayName"])
            ?? joinedName(dict)
            ?? "Magic Key Pass"
        let sku = string(dict["sku"]) ?? string(dict["productSku"]) ?? string(dict["productId"]) ?? ""
        let passType = string(dict["passType"])
            ?? string(dict["productType"])
            ?? string(dict["ticketType"])
            ?? string(dict["skuName"])
            ?? string(dict["productName"])
            ?? ""
        return MagicKeyPass(
            visualId: visualId,
            sku: sku,
            displayName: name,
            passType: passType,
            isSelected: true
        )
    }

    private static func walk(_ node: Any, visit: ([String: Any]) -> Void) {
        if let array = node as? [Any] {
            array.forEach { walk($0, visit: visit) }
            return
        }
        guard let dict = node as? [String: Any] else { return }
        visit(dict)
        dict.values.forEach { walk($0, visit: visit) }
    }

    private static func parsePassArray(_ value: Any?) -> [MagicKeyPass] {
        guard let array = value as? [[String: Any]] else { return [] }
        return array.compactMap { item in
            guard let visualId = string(item["visualId"]), !visualId.isEmpty else { return nil }
            return MagicKeyPass(
                visualId: visualId,
                sku: string(item["sku"]) ?? "",
                displayName: string(item["displayName"]) ?? "Magic Key Pass",
                passType: string(item["passType"]) ?? "",
                isSelected: true
            )
        }
    }

    private static func guestNames(from html: String) -> [String] {
        let text = html.replacingOccurrences(of: #"<[^>]+>"#, with: "\n", options: .regularExpression)
        let lines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var names: [String] = []
        for (index, line) in lines.enumerated() {
            let next = index + 1 < lines.count ? lines[index + 1] : ""
            let looksLikePass = next.range(of: #"magic key|inspire|believe|enchant|imagine|pass"#, options: [.regularExpression, .caseInsensitive]) != nil
            if let name = cleanedGuestName(line), looksLikePass || html.localizedCaseInsensitiveContains("Create Your Party") {
                if !names.contains(name) { names.append(name) }
            }
        }
        return names
    }

    private static func guestName(from text: String) -> String? {
        if let name = guestNames(from: text).first { return name }
        let stripped = text.replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
        return cleanedGuestName(stripped)
    }

    private static func cleanedGuestName(_ line: String) -> String? {
        let trimmed = line.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let withoutPass = trimmed.replacingOccurrences(
            of: #"\s+(Magic Key|Inspire Key|Believe Key|Enchant Key|Imagine Key|Dream Key|Inspire|Believe|Enchant|Imagine)$"#,
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )
        guard withoutPass.range(of: #"^[A-Z][A-Za-z'.-]+(?: [A-Z][A-Za-z'.-]+)+$"#, options: .regularExpression) != nil else {
            return nil
        }
        let lowered = withoutPass.lowercased()
        if ["inspire key", "believe key", "enchant key", "imagine key", "magic key", "create your party"].contains(lowered) {
            return nil
        }
        return withoutPass
    }

    private static func passType(from text: String) -> String {
        let lowered = text.lowercased()
        for type in ["inspire", "believe", "enchant", "imagine", "dream"] where lowered.contains(type) {
            return type.capitalized + " Key"
        }
        return lowered.contains("magic key") ? "Magic Key" : ""
    }

    private static func surroundingText(_ html: String, around needle: String) -> String {
        guard let range = html.range(of: needle) else { return html }
        let start = html.index(range.lowerBound, offsetBy: -180, limitedBy: html.startIndex) ?? html.startIndex
        let end = html.index(range.upperBound, offsetBy: 220, limitedBy: html.endIndex) ?? html.endIndex
        return String(html[start..<end])
    }

    private static func matches(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            guard match.numberOfRanges > 1, let swiftRange = Range(match.range(at: 1), in: text) else { return nil }
            return String(text[swiftRange])
        }
    }

    private static func firstMatch(_ pattern: String, in text: String) -> String? {
        matches(pattern, in: text).first
    }

    private static func joinedName(_ dict: [String: Any]) -> String? {
        let first = string(dict["firstName"]) ?? string(dict["guestFirstName"])
        let last = string(dict["lastName"]) ?? string(dict["guestLastName"])
        let parts = [first, last].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    private static func slug(_ name: String) -> String {
        name.lowercased().replacingOccurrences(of: " ", with: "-")
    }

    private static func string(_ value: Any?) -> String? {
        if let string = value as? String, !string.isEmpty { return string }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }

    private static func bool(_ value: Any?) -> Bool {
        if let bool = value as? Bool { return bool }
        if let number = value as? NSNumber { return number.boolValue }
        return false
    }
}
