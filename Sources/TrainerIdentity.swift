import Foundation

enum TrainerIdentity {
    // Decathlon product and SKU codes for the standard and Zwift editions.
    private static let d100Models: Set<String> = [
        "338332", "355194", "8735158", "8830222", "8830223", "8830224", "8883242"
    ]

    static func isCandidate(_ name: String) -> Bool {
        let name = normalized(name)
        return name.hasPrefix("VANRYSELHT") || explicitlyD100(name)
    }

    static func isD100(name: String, model: String?) -> Bool {
        guard isCandidate(name) else { return false }
        let model = normalized(model ?? "")
        if model.isEmpty { return explicitlyD100(normalized(name)) }
        return d100Models.contains(model) || model == "D100" || explicitlyD100(model)
    }

    private static func explicitlyD100(_ value: String) -> Bool {
        value.contains("VANRYSEL") && value.contains("D100")
    }

    private static func normalized(_ value: String) -> String {
        String(value.uppercased().filter { $0.isLetter || $0.isNumber })
    }
}
