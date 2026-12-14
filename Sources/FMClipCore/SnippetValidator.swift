import Foundation

public enum SnippetValidator {
    public struct Finding: Encodable {
        public let level, rule, message: String
        public let step: Int?
        public let name, hint: String?

        init(_ rule: String, _ message: String, step: Int? = nil, name: String? = nil, warning: Bool = false) {
            self.level = warning ? "warning" : "error"
            self.rule = rule
            self.message = message
            self.step = step
            self.name = name
            let example = rule == "S008" ? StepCatalog.suggestion(name ?? "") ?? name : name
            self.hint = example.map { "example-step \"\($0)\"" }
        }

        public var line: String {
            let whereAt = step.map { " step \($0) \"\(name ?? "")\"" } ?? ""
            return "\(level) \(rule)\(whereAt): \(message)" + (hint.map { " (\($0))" } ?? "")
        }
    }

    static func wrap(_ body: String, cls: FMClass) -> String {
        """
        <?xml version="1.0"?>
        <fmxmlsnippet type="\(cls == .XML2 ? "LayoutObjectList" : "FMObjectList")">
          \(body)
        </fmxmlsnippet>
        """
    }

    public static func skeleton(_ cls: FMClass) -> String {
        let body: String
        switch cls {
        case .XMSS: body = ##"<Step enable="True" id="89" name="# (comment)"><Text>replace me</Text></Step>"##
        case .XMTB: body = #"<BaseTable name="Table"><Field id="1" name="Field" dataType="Text" fieldType="Normal"/></BaseTable>"#
        case .XMFD: body = #"<Field id="1" name="Field" dataType="Text" fieldType="Normal"/>"#
        case .XML2: body = """
            <Layout>
                <Object type="Text" key="1">
                  <Bounds top="0" left="0" bottom="20" right="120"/>
                  <TextObj><CharacterStyleVector><Style><Data>replace me</Data></Style></CharacterStyleVector></TextObj>
                </Object>
              </Layout>
            """
        }
        return wrap(body, cls: cls)
    }

    public static func validate(_ data: Data, cls: FMClass) -> [Finding] {
        guard let doc = try? XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever]),
              let root = doc.rootElement() else { return [Finding("S001", "not well-formed XML")] }
        let type = cls == .XML2 ? "LayoutObjectList" : "FMObjectList"
        guard root.name == "fmxmlsnippet", Titles.attr(root, "type") == type else {
            return [Finding("S002", "expected <fmxmlsnippet type=\"\(type)\">")]
        }
        let object: String
        switch cls {
        case .XMSS: object = "Step"
        case .XMTB: object = "BaseTable"
        case .XMFD: object = "Field"
        case .XML2: object = "Layout"
        }
        let children = Titles.nodes(root, "*")
        guard !children.isEmpty else { return [Finding("S010", "no objects in snippet")] }
        if cls == .XMSS, children.contains(where: { $0.name == "Script" || $0.name == "ScriptCatalog" }) {
            return [Finding("S003", "use Step elements without a whole script wrapper")]
        }
        guard children.allSatisfy({ $0.name == object }), Titles.nodes(root, "text()[normalize-space()]").isEmpty,
              cls != .XML2 || children.allSatisfy({ !Titles.nodes($0, "Object").isEmpty }) else {
            return [Finding("S020", "\(cls.rawValue) requires \(object)" + (cls == .XML2 ? "/Object" : "") + " elements")]
        }
        var findings: [Finding] = []
        if !Titles.nodes(doc, "//comment()").isEmpty {
            findings.append(Finding("S011", "FileMaker drops XML comments on paste", warning: true))
        }
        guard cls == .XMSS else { return findings }

        var stack: [(index: Int, name: String, end: String, hasElse: Bool)] = []
        for (offset, node) in children.enumerated() {
            let name = Titles.attr(node, "name") ?? ""
            let index = offset + 1
            func report(_ rule: String, _ message: String, warning: Bool = false) {
                findings.append(Finding(rule, message, step: index, name: name, warning: warning))
            }
            for key in ["enable", "id", "name"] where (Titles.attr(node, key) ?? "").isEmpty {
                report("S004", "missing \(key) attribute")
            }
            guard let step = StepCatalog.lookup(name) else {
                if !name.isEmpty { report("S008", "unknown step name, run steps") }
                continue
            }
            if let id = Titles.attr(node, "id"), id != String(step.id) {
                report("S012", "id=\"\(id)\", expected \(step.id)", warning: true)
            }
            let params = step.params
            var allowed = Set(params.compactMap { $0.path.first })
            if params.contains(where: { $0.type == "fieldOrVariable" }) { allowed.insert("Text") }
            // Additional spellings and elements in the pinned templates.
            if step.name == "Configure Region Monitor Script" { allowed.insert("Text") }
            if step.name == "Configure AI Account" { allowed.insert("SetLLMAccout") }
            if step.name == "Go to Related Record" { allowed.insert("Animation") }
            let elements = Titles.nodes(node, "*")
            if step.selfClosing && !elements.isEmpty { report("S009", "this step takes no parameters", warning: true) }
            if !step.selfClosing && elements.isEmpty && !params.isEmpty {
                report("S009", "this step normally has child elements", warning: true)
            }
            for child in elements where !allowed.contains(child.name ?? "") {
                report("S013", "unknown child <\(child.name ?? "")>", warning: true)
            }
            for param in params {
                let path = param.path.joined(separator: "/")
                let matches = Titles.nodes(node, path)
                // FileMaker supplies this internal marker on paste for natural-language queries.
                if param.required == true && matches.isEmpty && !(step.name == "Perform Semantic Find" && path == "UniversalPathList") {
                    report("S014", "missing required \(path)")
                }
                guard let attr = param.xmlAttr else { continue }
                for element in matches {
                    guard let value = Titles.attr(element, attr) else { continue }
                    if param.type == "boolean", !["True", "False"].contains(value) {
                        report("S016", "\(path) \(attr) must be True or False", warning: true)
                    } else if param.type == "enum", let values = param.enumValues, !values.contains(value) {
                        report("S015", "\(path) \(attr) must be one of \(values.joined(separator: ", "))", warning: true)
                    }
                }
            }

            guard let block = step.blockPair, let partner = block.partners.first else { continue }
            switch block.role {
            case "open":
                stack.append((index, step.name, partner, false))
            case "close":
                if stack.last?.name == partner { stack.removeLast() }
                else { report("S005", "no matching \(partner)") }
            case "middle":
                if stack.last?.name != partner { report("S006", "outside \(partner)") }
                else if stack.last?.hasElse == true { report("S006", "cannot follow Else") }
                else if step.name == "Else" { stack[stack.count - 1].hasElse = true }
            case "inner":
                if !stack.contains(where: { $0.name == partner }) { report("S007", "outside \(partner)") }
            default: break
            }
        }
        for block in stack {
            findings.append(Finding("S005", "no matching \(block.end)", step: block.index, name: block.name))
        }
        return findings
    }
}
