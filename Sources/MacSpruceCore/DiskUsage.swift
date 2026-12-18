import Foundation
import CoreGraphics

public struct DiskNode: Identifiable, Hashable, Sendable {
    public var id: String { url.path }
    public let url: URL
    public let size: Int64
    public let isDirectory: Bool
    public var name: String { url.lastPathComponent }
}

public enum DiskScanner {
    /// Taille des éléments directement contenus dans un dossier (lecture seule, liens non suivis, annulable).
    public static func children(of dir: URL) async throws -> [DiskNode] {
        let list = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])) ?? []
        return try await withThrowingTaskGroup(of: DiskNode?.self) { group in
            var nodes: [DiskNode] = []
            var it = list.makeIterator()
            func add() -> Bool {
                guard let u = it.next() else { return false }
                group.addTask {
                    try Task.checkCancellation()
                    let v = try? u.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                    if v?.isSymbolicLink == true { return nil }
                    let size = (try? FileSizer.allocatedSize(of: u)) ?? 0
                    return DiskNode(url: u, size: size, isDirectory: v?.isDirectory == true)
                }
                return true
            }
            for _ in 0..<4 { _ = add() }
            while let r = try await group.next() {
                if let r { nodes.append(r) }
                _ = add()
            }
            return nodes.sorted { $0.size > $1.size }
        }
    }
}

/// Carte proportionnelle (algorithme « squarified »).
public enum Treemap {
    public static func layout(_ values: [Double], in rect: CGRect) -> [CGRect] {
        var result = Array(repeating: CGRect.zero, count: values.count)
        let idx = values.indices.filter { values[$0] > 0 }
        let total = idx.reduce(0) { $0 + values[$1] }
        guard total > 0, rect.width > 0, rect.height > 0 else { return result }
        let scale = Double(rect.width * rect.height) / total
        let areas = idx.map { values[$0] * scale }
        var r = rect
        var i = 0
        func worst(_ row: ArraySlice<Double>, _ side: Double) -> Double {
            let s = row.reduce(0, +)
            guard let mx = row.max(), let mn = row.min(), s > 0, mn > 0 else { return .infinity }
            return max(side * side * mx / (s * s), s * s / (side * side * mn))
        }
        while i < areas.count {
            let side = Double(min(r.width, r.height))
            var j = i + 1
            var best = worst(areas[i..<j], side)
            while j < areas.count {
                let w = worst(areas[i..<(j + 1)], side)
                if w <= best { best = w; j += 1 } else { break }
            }
            let sum = areas[i..<j].reduce(0, +)
            if r.width >= r.height {
                let w = CGFloat(sum) / r.height
                var y = r.minY
                for k in i..<j { let h = CGFloat(areas[k]) / w; result[idx[k]] = CGRect(x: r.minX, y: y, width: w, height: h); y += h }
                r = CGRect(x: r.minX + w, y: r.minY, width: max(0, r.width - w), height: r.height)
            } else {
                let h = CGFloat(sum) / r.width
                var x = r.minX
                for k in i..<j { let w = CGFloat(areas[k]) / h; result[idx[k]] = CGRect(x: x, y: r.minY, width: w, height: h); x += w }
                r = CGRect(x: r.minX, y: r.minY + h, width: r.width, height: max(0, r.height - h))
            }
            i = j
        }
        return result
    }
}
