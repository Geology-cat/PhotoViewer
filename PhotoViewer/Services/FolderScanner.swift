import Foundation

/// フォルダ内の写真ファイルとサブフォルダを列挙する
enum FolderScanner {
    private static let fileKeys: [URLResourceKey] = [
        .isRegularFileKey, .fileSizeKey, .contentModificationDateKey, .isHiddenKey, .isDirectoryKey,
    ]

    struct ScanResult: Sendable {
        var items: [PhotoItem]
        /// 拡張子を除いたパス（小文字）→ 実在するサイドカーの URL
        var sidecars: [String: URL]
        /// サイドカーの更新日（変わったものだけ読み直すため）
        var sidecarDates: [URL: Date]
    }

    static func sidecarKey(_ url: URL) -> String {
        url.deletingPathExtension().path.lowercased()
    }

    /// 写真とサイドカー（.xmp）を列挙する
    static func scan(_ folder: URL, recursive: Bool = false) -> ScanResult {
        var sidecars: [String: URL] = [:]
        var dates: [URL: Date] = [:]
        let items = scanPhotos(in: folder, recursive: recursive) { u in
            if u.pathExtension.lowercased() == "xmp" {
                // 更新日は列挙時に読み込み済みの元の URL から取り、キーには作り直した URL を使う
                let date = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                let native = u.swiftNative(isDirectory: false)
                sidecars[sidecarKey(native)] = native
                dates[native] = date ?? .distantPast
            }
        }
        return ScanResult(items: items, sidecars: sidecars, sidecarDates: dates)
    }

    /// フォルダ直下（recursive なら配下すべて）の対応ファイルを列挙する
    /// - Parameter other: 対応形式以外のファイルを受け取る（サイドカー収集用）
    static func scanPhotos(in folder: URL, recursive: Bool = false, other: (URL) -> Void = { _ in }) -> [PhotoItem] {
        let fm = FileManager.default
        var urls: [URL] = []
        // 隠したサイドカー（隠し属性の付いた .xmp）も集めるため、OS の「隠しファイルを飛ばす」は使わず自分で選り分ける
        if recursive {
            let e = fm.enumerator(at: folder, includingPropertiesForKeys: fileKeys,
                                  options: [.skipsPackageDescendants])
            while let u = e?.nextObject() as? URL {
                switch classify(u) {
                case .photo: urls.append(u)
                case .other: other(u)
                case .hidden:
                    // ファイルのときに呼ぶと、直前に入ったフォルダの残りまで飛ばしてしまうため、フォルダのときだけ呼ぶ
                    if (try? u.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { e?.skipDescendants() }
                }
            }
        } else {
            let all = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: fileKeys,
                                                   options: [.skipsPackageDescendants])) ?? []
            for u in all {
                switch classify(u) {
                case .photo: urls.append(u)
                case .other: other(u)
                case .hidden: break
                }
            }
        }
        var items: [PhotoItem] = []
        items.reserveCapacity(urls.count)
        for u in urls {
            guard let v = try? u.resourceValues(forKeys: Set(fileKeys)), v.isRegularFile == true else { continue }
            items.append(PhotoItem(url: u, fileSize: Int64(v.fileSize ?? 0),
                                   modificationDate: v.contentModificationDate ?? .distantPast))
        }
        return items
    }

    private enum Entry { case photo, other, hidden }

    /// 列挙したものを、写真・その他（サイドカーの候補）・飛ばすもの（隠しファイル・隠しフォルダ）に分ける
    /// - 名前が「.」で始まるもの（._ で始まる AppleDouble など）は、サイドカーでも飛ばす
    /// - 隠し属性の付いたものは、.xmp だけを残す
    private static func classify(_ url: URL) -> Entry {
        if url.lastPathComponent.hasPrefix(".") { return .hidden }
        if url.pathExtension.lowercased() == "xmp" { return .other }
        if (try? url.resourceValues(forKeys: [.isHiddenKey]))?.isHidden == true { return .hidden }
        return SupportedFormats.isSupported(url) ? .photo : .other
    }

    /// サブフォルダ一覧（隠しフォルダ・パッケージ（.app や .photoslibrary）は除く）
    static func subfolders(of folder: URL) -> [URL] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey]
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
        return urls.filter { u in
            guard let v = try? u.resourceValues(forKeys: Set(keys)) else { return false }
            return v.isDirectory == true && v.isPackage != true
        }
        .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }
}
