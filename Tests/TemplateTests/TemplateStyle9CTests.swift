import Engine
import Foundation
import Testing

// The templates' project styles (engine Roadmap 9C): the action template is stylized (its own
// palette, matte surfaces, worn edges, 256 px/m looks), the platformer is pixel art (PICO-8
// locked, 16 pixels per unit). Every styled asset in them matches its style, so a project made
// from one starts clean and `style.check` only reports what the user adds.

@MainActor
@Suite(.serialized)
struct TemplateStyle9CTests {
    @Test(arguments: Template9B.allCases)
    func templateAssetsMatchTheirStyle9C(_ template: Template9B) throws {
        let database = AssetDatabase(project: try Project.open(at: template.folder))
        let report = database.refresh()
        #expect(database.waitForAll())
        #expect(!report.warnings.contains { $0.hasPrefix(ProjectStyle.fileName) }, "\(report.warnings)")
        let style = try #require(database.projectStyle())
        #expect(style.preset == (template == .action ? ProjectStylePreset.stylized : .pixelArt).rawValue)
        let check = database.styleCheck()
        #expect(check.checked > 0)
        #expect(check.issues.isEmpty, "\(template): \(check.issues.map(\.message))")
    }
}
