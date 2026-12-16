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
            self.hint = rule == "S008" || name == "" ? nil : name.map { "example-step \"\($0)\"" }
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
        case .XMSC: body = #"<Script includeInMenu="False" runFullAccess="False" id="1" name="New Script"><Step enable="True" id="93" name="Beep"/></Script>"#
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
        let objects: [String]
        switch cls {
        case .XMSC: objects = ["Script", "Group"]
        case .XMSS: objects = ["Step"]
        case .XMTB: objects = ["BaseTable"]
        case .XMFD: objects = ["Field"]
        case .XML2: objects = ["Layout"]
        }
        let children = Titles.nodes(root, "*")
        guard !children.isEmpty else { return [Finding("S010", "no objects in snippet")] }
        if cls == .XMSS, children.contains(where: { ["Script", "Group", "ScriptCatalog"].contains($0.name) }) {
            return [Finding("S003", "use Step elements without a whole script wrapper")]
        }
        guard children.allSatisfy({ objects.contains($0.name ?? "") }), Titles.nodes(root, "text()[normalize-space()]").isEmpty,
              cls != .XML2 || children.allSatisfy({ !Titles.nodes($0, "Object").isEmpty }) else {
            return [Finding("S020", "\(cls.rawValue) requires \(objects.joined(separator: " or "))" + (cls == .XML2 ? "/Object" : "") + " elements")]
        }
        if cls == .XMSC { return [] }
        var findings: [Finding] = []
        if !Titles.nodes(doc, "//comment()").isEmpty {
            findings.append(Finding("S011", "FileMaker drops XML comments on paste", warning: true))
        }
        guard cls == .XMSS else { return findings }

        var stack: [(index: Int, name: String, hasElse: Bool)] = []
        for (offset, node) in children.enumerated() {
            let name = Titles.attr(node, "name") ?? ""
            let index = offset + 1
            func report(_ rule: String, _ message: String, error: Bool = false) {
                findings.append(Finding(rule, message, step: index, name: name, warning: !error))
            }
            for key in ["enable", "id", "name"] where (Titles.attr(node, key) ?? "").isEmpty {
                report("S004", "missing \(key) attribute")
            }
            guard let step = StepCatalog.lookup(name) else {
                if !name.isEmpty { report("S008", "unknown step name, run steps") }
                continue
            }
            if let id = Titles.attr(node, "id"), id != String(step.id) {
                report("S012", "id=\"\(id)\", expected \(step.id)")
            }
            let params = step.params
            var allowed = Set(params.compactMap { $0.path.first })
            allowed.formUnion(["DisableStepCollapsed", "StepCollapsed", "Breakpoint"])
            if params.contains(where: { $0.type == "fieldOrVariable" }) { allowed.insert("Text") }
            // Additional spellings and elements in the pinned templates.
            if step.name == "Configure Region Monitor Script" { allowed.insert("Text") }
            if step.name == "Configure AI Account" { allowed.insert("SetLLMAccout") }
            if step.name == "Go to Related Record" { allowed.insert("Animation") }
            for child in Titles.nodes(node, "*") where !allowed.contains(child.name ?? "") {
                report("S013", "unknown child <\(child.name ?? "")>")
            }
            for param in params {
                let path = param.path.joined(separator: "/")
                let matches = Titles.nodes(node, path)
                // FileMaker supplies this internal marker on paste for natural-language queries.
                if param.required == true && matches.isEmpty && !(step.name == "Perform Semantic Find" && path == "UniversalPathList") {
                    report("S014", "catalog expects \(path)")
                }
                guard let attr = param.xmlAttr else { continue }
                for element in matches {
                    guard let value = Titles.attr(element, attr) else { continue }
                    if param.type == "boolean", !["True", "False"].contains(value) {
                        report("S016", "\(path) \(attr) must be True or False")
                    } else if param.type == "enum", let values = param.enumValues, !values.contains(value) {
                        report("S015", "\(path) \(attr) must be one of \(values.joined(separator: ", "))")
                    }
                }
            }

            // Transactions can cross an If or Loop. Only these two blocks must nest.
            switch step.name {
            case "If", "Loop":
                stack.append((index, step.name, false))
            case "End If", "End Loop":
                let partner = String(step.name.dropFirst(4))
                if stack.last?.name == partner { stack.removeLast() }
                else { report("S005", "no matching \(partner)", error: true) }
            case "Else", "Else If":
                if stack.last?.name != "If" { report("S006", "outside If", error: true) }
                else if stack.last?.hasElse == true { report("S006", "cannot follow Else", error: true) }
                else if step.name == "Else" { stack[stack.count - 1].hasElse = true }
            case "Exit Loop If":
                if !stack.contains(where: { $0.name == "Loop" }) { report("S007", "outside Loop") }
            default: break
            }
        }
        for block in stack {
            findings.append(Finding("S005", "no matching End \(block.name)", step: block.index, name: block.name))
        }
        return findings
    }
}
