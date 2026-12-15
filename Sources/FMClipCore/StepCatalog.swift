import Foundation

public struct StepCatalog: Decodable {
    public let id: Int
    public var name: String
    public let category: String
    public let selfClosing: Bool
    public let fmMin: String
    public let helpUrl: String?
    public let blockPair: Block?
    let params: [Param]

    public struct Block: Codable {
        public let role: String
        public let partners: [String]
    }

    struct Param: Decodable {
        let type: String
        let xmlElement: String
        let parentElement, wrapperElement, xmlAttr: String?
        let required: Bool?
        let enumValues: [String]?

        var path: [String] { [parentElement, wrapperElement, xmlElement].compactMap { $0 } }
    }

    public static let all: [StepCatalog] = {
        var steps = try! JSONDecoder().decode([StepCatalog].self, from: Data(StepData.catalog.utf8))
        for i in steps.indices { steps[i].name = steps[i].name.trimmingCharacters(in: .whitespaces) }
        return steps.sorted { ($0.category, $0.name) < ($1.category, $1.name) }
    }()

    public static func lookup(_ name: String) -> StepCatalog? {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return all.first { $0.name.caseInsensitiveCompare(key) == .orderedSame }
    }

    public var template: (xml: String, notes: String) {
        let text = StepData.templates[id]!
        let end = text.range(of: "</fmxmlsnippet>")!.upperBound
        return (String(text[..<end]), text[end...].trimmingCharacters(in: .whitespacesAndNewlines))
    }

    public static let source = "agentic-fm template (Apache-2.0), commit " + StepData.commit

    /// Include archived and disabled steps. A clip added with --force may be unreadable.
    public func example(in store: HistoryStore) -> (xml: String, source: String)? {
        for entry in store.entries.sorted(by: { $0.time > $1.time }) where entry.cls == .XMSS {
            guard let doc = try? XMLDocument(data: store.data(for: entry), options: [.nodeLoadExternalEntitiesNever, .nodePreserveCDATA])
            else { continue }
            for step in Titles.nodes(doc, "/fmxmlsnippet/Step") {
                let value = Titles.attr(step, "name") ?? ""
                if value.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(name) == .orderedSame {
                    let xml = SnippetValidator.wrap(step.xmlString, cls: .XMSS)
                    // Extracting one step leaves its block partners behind.
                    let findings = SnippetValidator.validate(Data(xml.utf8), cls: .XMSS)
                    guard findings.allSatisfy({ $0.rule == "S005" || $0.rule == "S006" }) else { continue }
                    return (xml, "history \(entry.id) (\(entry.source))")
                }
            }
        }
        return nil
    }
}
