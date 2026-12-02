import Foundation
import Tauri
import UIKit
import UniformTypeIdentifiers

/// Keeps provider I/O off UIKit's thread and retains a folder's security scope until replaced or revoked.
final class SourceDirectoryAccess: NSObject, UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate {
    private let bookmarkKey = "keyskin.source-directory-bookmark"
    private let fileQueue = DispatchQueue(label: "keyskin.source-directory", qos: .userInitiated)
    private var pending: Invoke?
    private weak var picker: UIDocumentPickerViewController?
    private var resolving = false
    // Accessed only on fileQueue, including when restoring or clearing the bookmark.
    private var activeURL: URL?

    func choose(_ invoke: Invoke, presenter: UIViewController) {
        guard pending == nil, presenter.presentedViewController == nil else {
            invoke.reject("请先关闭当前系统窗口再选择文件夹")
            return
        }
        let controller: UIDocumentPickerViewController
        if #available(iOS 14.0, *) {
            controller = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        } else {
            controller = UIDocumentPickerViewController(documentTypes: ["public.folder"], in: .open)
        }
        pending = invoke
        resolving = false
        picker = controller
        controller.delegate = self
        controller.allowsMultipleSelection = false
        controller.presentationController?.delegate = self
        presenter.present(controller, animated: true)
    }

    func restore(_ invoke: Invoke) {
        fileQueue.async {
            do {
                guard let data = UserDefaults.standard.data(forKey: self.bookmarkKey) else {
                    DispatchQueue.main.async { invoke.resolve("") }
                    return
                }
                var stale = false
                let url = try URL(
                    resolvingBookmarkData: data,
                    options: .withoutUI,
                    relativeTo: nil,
                    bookmarkDataIsStale: &stale
                )
                let path = try self.activate(url, persist: stale)
                DispatchQueue.main.async { invoke.resolve(path) }
            } catch {
                UserDefaults.standard.removeObject(forKey: self.bookmarkKey)
                DispatchQueue.main.async {
                    invoke.reject("无法恢复“文件”文件夹授权：\(error.localizedDescription)")
                }
            }
        }
    }

    func suspend(_ invoke: Invoke) {
        fileQueue.async {
            self.stopAccess()
            DispatchQueue.main.async { invoke.resolve() }
        }
    }

    func clear(_ invoke: Invoke) {
        fileQueue.async {
            self.stopAccess()
            UserDefaults.standard.removeObject(forKey: self.bookmarkKey)
            DispatchQueue.main.async { invoke.resolve() }
        }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard controller === picker, pending != nil, !resolving else { return }
        guard let url = urls.first else { cancel(controller); return }
        resolving = true
        // Dismiss before provider/bookmark I/O: it can block on iCloud or another Files provider.
        dismiss(controller) {
            self.fileQueue.async {
                let result: Result<String, Error>
                do { result = .success(try self.activate(url, persist: true)) }
                catch { result = .failure(error) }
                DispatchQueue.main.async {
                    guard let invoke = self.takePending() else { return }
                    switch result {
                    case .success(let path): invoke.resolve(path)
                    case .failure(let error):
                        invoke.reject("无法授权所选文件夹：\(error.localizedDescription)")
                    }
                }
            }
        }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        cancel(controller)
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        guard presentationController.presentedViewController === picker, !resolving else { return }
        takePending()?.reject("cancelled")
    }

    private func cancel(_ controller: UIDocumentPickerViewController) {
        guard controller === picker, !resolving else { return }
        resolving = true
        dismiss(controller) { self.takePending()?.reject("cancelled") }
    }

    private func dismiss(_ controller: UIViewController, completion: @escaping () -> Void) {
        if controller.presentingViewController != nil {
            controller.dismiss(animated: true, completion: completion)
        } else { completion() }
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
            let values = try url.resourceValues(forKeys: [.isDirectoryKey])
            guard values.isDirectory == true else {
                throw NSError(domain: "KeySkinFiles", code: 2, userInfo: [
                    NSLocalizedDescriptionKey: "请选择文件夹，而不是文件"
                ])
            }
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
        defer {
            pending = nil
            picker = nil
            resolving = false
        }
        return pending
    }
}
