import Foundation
import Tauri
import UIKit

struct FileExportArgs: Decodable {
    let name: String
    let data: String
}

/// iOS exports an existing file; it cannot safely implement a desktop "choose path, then write" dialog.
final class FileExportAccess: NSObject, UIDocumentPickerDelegate {
    private var pending: Invoke?
    private var temporaryDirectory: URL?

    func exportFile(_ invoke: Invoke, args: FileExportArgs, presenter: UIViewController) {
        guard pending == nil, presenter.presentedViewController == nil else {
            invoke.reject("请先关闭当前系统窗口再保存")
            return
        }
        guard !args.name.isEmpty, args.name != ".", args.name != "..",
              !args.name.contains("/"), !args.name.contains("\\"), !args.name.contains("\0"),
              let data = Data(base64Encoded: args.data) else {
            invoke.reject("导出文件名或内容无效")
            return
        }
        do {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            temporaryDirectory = directory
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: nil)
            let source = directory.appendingPathComponent(args.name)
            try data.write(to: source, options: .atomic)
            let picker: UIDocumentPickerViewController
            if #available(iOS 14.0, *) {
                picker = UIDocumentPickerViewController(forExporting: [source], asCopy: true)
            } else {
                picker = UIDocumentPickerViewController(url: source, in: .exportToService)
            }
            pending = invoke
            picker.delegate = self
            presenter.present(picker, animated: true)
        } catch {
            cleanup()
            invoke.reject("无法生成导出文件：\(error.localizedDescription)")
        }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        let invoke = pending
        pending = nil
        let path = urls.first?.path ?? ""
        cleanup()
        invoke?.resolve(path)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        let invoke = pending
        pending = nil
        cleanup()
        invoke?.resolve("")
    }

    private func cleanup() {
        if let directory = temporaryDirectory { try? FileManager.default.removeItem(at: directory) }
        temporaryDirectory = nil
    }
}
