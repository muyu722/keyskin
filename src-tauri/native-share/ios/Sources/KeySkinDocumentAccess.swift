import Foundation
import Tauri
import UIKit
import UniformTypeIdentifiers

/// Keeps a user-selected Files folder authorized for the lifetime of the process and across launches.
final class SourceDirectoryAccess: NSObject, UIDocumentPickerDelegate {
    private let bookmarkKey = "keyskin.source-directory-bookmark"
    private var pending: Invoke?
    private var activeURL: URL?

    func choose(_ invoke: Invoke, presenter: UIViewController) {
        guard pending == nil, presenter.presentedViewController == nil else {
            invoke.reject("请先关闭当前系统窗口再选择文件夹")
            return
        }
        let picker: UIDocumentPickerViewController
        if #available(iOS 14.0, *) {
            picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        } else {
            picker = UIDocumentPickerViewController(documentTypes: ["public.folder"], in: .open)
        }
        pending = invoke
        picker.delegate = self
        picker.allowsMultipleSelection = false
        presenter.present(picker, animated: true)
    }

    func restore(_ invoke: Invoke) {
        do {
            guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else {
                invoke.resolve("")
                return
            }
            var stale = false
            let url = try URL(
                resolvingBookmarkData: data,
                options: .withoutUI,
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            )
            let path = try activate(url, persist: stale)
            invoke.resolve(path)
        } catch {
            UserDefaults.standard.removeObject(forKey: bookmarkKey)
            invoke.reject("无法恢复“文件”文件夹授权：\(error.localizedDescription)")
        }
    }

    func suspend(_ invoke: Invoke) {
        stopAccess()
        invoke.resolve()
    }

    func clear(_ invoke: Invoke) {
        stopAccess()
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
        invoke.resolve()
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let invoke = takePending() else { return }
        guard let url = urls.first else {
            invoke.reject("cancelled")
            return
        }
        do {
            invoke.resolve(try activate(url, persist: true))
        } catch {
            invoke.reject("无法授权所选文件夹：\(error.localizedDescription)")
        }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        takePending()?.reject("cancelled")
    }

    private func activate(_ url: URL, persist: Bool = false) throws -> String {
        if activeURL == url {
            if persist { try saveBookmark(for: url) }
            return url.path
        }
        guard url.startAccessingSecurityScopedResource() else {
            throw NSError(domain: "KeySkinFiles", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "系统没有授予文件夹访问权限"
            ])
        }
        do {
            if persist { try saveBookmark(for: url) }
            let previous = activeURL
            activeURL = url
            previous?.stopAccessingSecurityScopedResource()
            return url.path
        } catch {
            url.stopAccessingSecurityScopedResource()
            throw error
        }
    }

    private func saveBookmark(for url: URL) throws {
        let data = try url.bookmarkData(
            options: .minimalBookmark,
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        UserDefaults.standard.set(data, forKey: bookmarkKey)
    }

    private func stopAccess() {
        activeURL?.stopAccessingSecurityScopedResource()
        activeURL = nil
    }

    private func takePending() -> Invoke? {
        defer { pending = nil }
        return pending
    }
}
