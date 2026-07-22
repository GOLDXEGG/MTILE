import CoreGraphics

enum LayoutKind: String {
    case masterStack = "master-stack"
    case bsp = "bsp"
    case grid = "grid"

    var next: LayoutKind {
        switch self {
        case .masterStack: return .bsp
        case .bsp: return .grid
        case .grid: return .masterStack
        }
    }
}

enum Layout {

    /// Compute a frame for each of `count` windows inside `area`.
    /// `area` is the target display's bounds in AX/global coordinates.
    /// `weights` (optional) gives each window a relative size; nil = even.
    static func frames(
        kind: LayoutKind,
        count: Int,
        area: CGRect,
        gap: CGFloat,
        outerPadding: CGFloat,
        masterRatio: CGFloat,
        weights: [Double]? = nil
    ) -> [CGRect] {
        guard count > 0 else { return [] }
        let field = area.insetBy(dx: outerPadding, dy: outerPadding)
        // Only honor weights that match the window count; otherwise fall back to even.
        let w = (weights?.count == count) ? weights : nil
        switch kind {
        case .masterStack:
            return masterStack(count: count, field: field, gap: gap, masterRatio: masterRatio, weights: w)
        case .bsp:
            return bsp(count: count, field: field, gap: gap, weights: w)
        case .grid:
            return grid(count: count, field: field, gap: gap)
        }
    }

    // MARK: - grid (balanced, near-square cells)

    private static func grid(count: Int, field: CGRect, gap: CGFloat) -> [CGRect] {
        let cols = max(1, Int(Double(count).squareRoot().rounded(.up)))
        let rows = (count + cols - 1) / cols   // integer ceil
        let cellH = (field.height - gap * CGFloat(rows - 1)) / CGFloat(rows)

        var rects: [CGRect] = []
        for i in 0..<count {
            let row = i / cols
            // Last row may hold fewer items; stretch them to fill the width.
            let itemsInRow = (row == rows - 1) ? (count - cols * (rows - 1)) : cols
            let col = i - row * cols
            let cellW = (field.width - gap * CGFloat(itemsInRow - 1)) / CGFloat(itemsInRow)
            let x = field.minX + CGFloat(col) * (cellW + gap)
            let y = field.minY + CGFloat(row) * (cellH + gap)
            rects.append(CGRect(x: x, y: y, width: cellW, height: cellH))
        }
        return rects
    }

    // MARK: - master / stack

    private static func masterStack(count: Int, field: CGRect, gap: CGFloat,
                                    masterRatio: CGFloat, weights: [Double]?) -> [CGRect] {
        if count == 1 { return [field] }

        let masterWidth = (field.width - gap) * masterRatio
        let stackWidth = field.width - gap - masterWidth
        let master = CGRect(x: field.minX, y: field.minY, width: masterWidth, height: field.height)

        let stackX = field.minX + masterWidth + gap
        let stackCount = count - 1
        // Stack cells use weights[1...]; master (weights[0]) fills full height regardless.
        let stackWeights = weights.map { Array($0.dropFirst()) }
        let heights = weightedSpans(total: field.height, gap: gap, count: stackCount, weights: stackWeights)

        var rects = [master]
        var y = field.minY
        for h in heights {
            rects.append(CGRect(x: stackX, y: y, width: stackWidth, height: h))
            y += h + gap
        }
        return rects
    }

    /// Split `total` length into `count` spans separated by `gap`, proportional to `weights`.
    private static func weightedSpans(total: CGFloat, gap: CGFloat, count: Int, weights: [Double]?) -> [CGFloat] {
        guard count > 0 else { return [] }
        let usable = total - gap * CGFloat(count - 1)
        let ws: [Double]
        if let weights, weights.count == count, weights.reduce(0, +) > 0 {
            ws = weights
        } else {
            ws = Array(repeating: 1.0, count: count)
        }
        let sum = CGFloat(ws.reduce(0, +))
        return ws.map { usable * CGFloat($0) / sum }
    }

    // MARK: - binary space partition (fibonacci/spiral)

    private static func bsp(count: Int, field: CGRect, gap: CGFloat, weights: [Double]?) -> [CGRect] {
        let ws = (weights?.count == count) ? weights! : Array(repeating: 1.0, count: count)
        var rects = split(field, weights: ws)
        let half = gap / 2
        rects = rects.map { $0.insetBy(dx: half, dy: half) }
        return rects
    }

    private static func split(_ rect: CGRect, weights: [Double]) -> [CGRect] {
        if weights.count <= 1 { return [rect] }
        let first = max(weights[0], 0.0001)
        let rest = Array(weights.dropFirst())
        let restSum = max(rest.reduce(0, +), 0.0001)
        let frac = CGFloat(first / (first + restSum))

        if rect.width >= rect.height {
            let w = rect.width * frac
            let a = CGRect(x: rect.minX, y: rect.minY, width: w, height: rect.height)
            let b = CGRect(x: rect.minX + w, y: rect.minY, width: rect.width - w, height: rect.height)
            return [a] + split(b, weights: rest)
        } else {
            let h = rect.height * frac
            let a = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: h)
            let b = CGRect(x: rect.minX, y: rect.minY + h, width: rect.width, height: rect.height - h)
            return [a] + split(b, weights: rest)
        }
    }
}
