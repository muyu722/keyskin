import Tauri
import UIKit

struct ChromeItem: Decodable, Equatable {
    let id: String
    let title: String
    let label: String
    let icon: String?
    let enabled: Bool
    let selected: Bool
    let primary: Bool
    let busy: Bool
}

struct ChromeRect: Decodable, Equatable {
    let x: CGFloat
    let y: CGFloat
    let width: CGFloat
    let height: CGFloat

    func frame(origin: CGPoint, scale: CGFloat) -> CGRect {
        CGRect(x: origin.x + x * scale, y: origin.y + y * scale, width: width * scale, height: height * scale)
    }
}

struct ChromeAction: Decodable {
    let item: ChromeItem
    let box: ChromeRect
    let clip: ChromeRect
    let group: String?
    let webInput: Bool?
}

struct ProjectRow: Decodable, Equatable {
    let item: ChromeItem
    let depth: Int
    let heading: Bool
}

struct ProjectSnapshot: Decodable, Equatable {
    let segment: Int
    let rows: [ProjectRow]
    let tools: [ChromeItem]
    let search: String?
}

struct MoreRow: Decodable, Equatable {
    let item: ChromeItem
    let heading: Bool
    let detail: String?
}

struct EditorSnapshot: Decodable, Equatable {
    let title: String
    let dirty: Bool
    let project: ChromeItem?
    let undo: ChromeItem?
    let redo: ChromeItem?
    let rename: ChromeItem?
    let rows: [MoreRow]
}

struct ChromeSnapshot: Decodable {
    let session: String
    let sequence: Int
    let tabs: [ChromeItem]
    let showTabs: Bool
    let dark: Bool
    let width: CGFloat
    let height: CGFloat
    let actions: [ChromeAction]
    let icons: [String: String]
    let project: ProjectSnapshot?
    let editor: EditorSnapshot?
    let otherModal: Bool
    let reduceMotion: Bool
}

struct ChromeArgs: Decodable {
    let snapshot: ChromeSnapshot
    let events: Channel?
}

struct ChromeEvent: Encodable {
    let kind: String
    let id: String
    var x: CGFloat? = nil
    var y: CGFloat? = nil
    var taps: Int? = nil
    var dismissed: Bool? = nil
}
