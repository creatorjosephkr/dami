import AppKit
import CoreGraphics
import Vision

struct DetectedModal: Equatable {
    /// Global CoreGraphics rect (top-left origin, logical points).
    let rect: CGRect
    /// Estimated corner radius in logical points (0 for sharp corners).
    let cornerRadius: CGFloat
    /// Confidence/quality score (higher is better).
    let score: Double
}

/// Detects custom in-window modal dialogs (e.g. Electron, web, SwiftUI, Flutter overlays)
/// using continuous 4-sided 1px border detection, dimmed-backdrop contrast analysis,
/// and Vision rectangle detection, followed by full-resolution edge snapping and
/// corner-radius estimation.
enum ModalRegionDetector {
    /// Detects candidate modals inside `clippedWindowFrame`.
    /// IMPORTANT: `clippedWindowFrame` MUST be the exact global CG rect that `windowImage` covers
    /// (i.e. `window.frame.intersection(display.frame)`), otherwise coordinates shift on partially off-screen windows.
    static func detectModals(
        in clippedWindowFrame: CGRect,
        windowImage: CGImage
    ) -> [DetectedModal] {
        let imgW = windowImage.width
        let imgH = windowImage.height
        guard imgW > 80, imgH > 60, clippedWindowFrame.width > 120, clippedWindowFrame.height > 90 else {
            return []
        }

        let scaleX = clippedWindowFrame.width / CGFloat(imgW)
        let scaleY = clippedWindowFrame.height / CGFloat(imgH)
        let avgScale = 0.5 * (CGFloat(imgW) / clippedWindowFrame.width + CGFloat(imgH) / clippedWindowFrame.height)

        var rawCandidates: [(rect: CGRect, priority: Double)] = []

        // 1. Primary: Continuous 4-sided border detector (handles dark-on-dark, light-on-dim,
        //    and modals with bright content/blurred backdrops behind them).
        let borderRects = detectBorderRectangles(
            in: windowImage,
            windowFrame: clippedWindowFrame,
            scaleX: scaleX,
            scaleY: scaleY
        )
        for item in borderRects {
            rawCandidates.append((item.rect, 3.0 + item.score))
        }

        // 2. Secondary: Vision rectangle detector.
        let visionRects = detectVisionRectangles(in: windowImage, windowFrame: clippedWindowFrame)
        for r in visionRects {
            let areaRatio = (r.width * r.height) / max(1, clippedWindowFrame.width * clippedWindowFrame.height)
            rawCandidates.append((r, 1.5 - areaRatio * 0.4))
        }

        // 3. Fallback: Dimmed-backdrop / scrim contrast detector.
        if let scrimRects = detectScrimModals(
            in: windowImage,
            windowFrame: clippedWindowFrame,
            scaleX: scaleX,
            scaleY: scaleY
        ) {
            for r in scrimRects {
                let areaRatio = (r.width * r.height) / max(1, clippedWindowFrame.width * clippedWindowFrame.height)
                rawCandidates.append((r, 1.2 - areaRatio * 0.3))
            }
        }

        // Filter out rects that are too small or almost the entire window (including content area below titlebar).
        let filtered = rawCandidates.filter { item in
            let r = item.rect.intersection(clippedWindowFrame)
            guard !r.isNull, r.width >= 90, r.height >= 60 else { return false }
            let widthRatio = r.width / clippedWindowFrame.width
            let heightRatio = r.height / clippedWindowFrame.height
            let areaRatio = widthRatio * heightRatio
            if widthRatio > 0.97 && heightRatio > 0.92 { return false }
            if areaRatio > 0.94 { return false }
            return true
        }

        // Snap candidates to exact full-res 1px outer border lines (and extend bottom if side borders continue).
        let snapped: [DetectedModal] = filtered.compactMap { item in
            let pxRect = CGRect(
                x: (item.rect.minX - clippedWindowFrame.minX) / scaleX,
                y: (item.rect.minY - clippedWindowFrame.minY) / scaleY,
                width: item.rect.width / scaleX,
                height: item.rect.height / scaleY
            )
            let snappedPx = snapRectToBorders(pxRect, in: windowImage, searchRadiusPx: max(6, Int((14 * avgScale).rounded())))
            let horizExtendedPx = extendSidesAlongHorizBorders(snappedPx, in: windowImage, pixelScale: avgScale)
            let topExtendedPx = extendTopAlongSideBorders(horizExtendedPx, in: windowImage, pixelScale: avgScale)
            let refinedPx = extendBottomAlongSideBorders(topExtendedPx, in: windowImage, pixelScale: avgScale)
            guard refinedPx.width >= 90 * avgScale, refinedPx.height >= 60 * avgScale else { return nil }

            let borderScore = evaluateFullResBorderCoverage(refinedPx, in: windowImage)
            let radiusPx = estimateCornerRadius(for: refinedPx, in: windowImage, pixelScale: avgScale)
            let radiusPt = (radiusPx / avgScale).rounded()

            let globalRect = CGRect(
                x: clippedWindowFrame.minX + refinedPx.minX * scaleX,
                y: clippedWindowFrame.minY + refinedPx.minY * scaleY,
                width: refinedPx.width * scaleX,
                height: refinedPx.height * scaleY
            ).intersection(clippedWindowFrame)
            guard !globalRect.isNull, globalRect.width >= 90, globalRect.height >= 60 else { return nil }

            return DetectedModal(
                rect: globalRect,
                cornerRadius: min(max(0, radiusPt), 28),
                score: item.priority + borderScore * 2.5
            )
        }

        // Deduplicate heavily overlapping candidates, keeping the highest-scored one.
        let sortedByScore = snapped.sorted { $0.score > $1.score }
        var kept: [DetectedModal] = []
        for candidate in sortedByScore {
            if kept.contains(where: { iou($0.rect, candidate.rect) > 0.68 }) {
                continue
            }
            kept.append(candidate)
        }

        // Sort by score descending, preferring larger enclosing modal cards when score is very close
        // (so clicking inside a modal picks the whole modal instead of an inner thumbnail).
        return kept.sorted { a, b in
            if abs(a.score - b.score) > 0.6 {
                return a.score > b.score
            }
            return (a.rect.width * a.rect.height) > (b.rect.width * b.rect.height)
        }
    }

    /// Selects the best modal containing `point`, preferring the outermost enclosing modal
    /// container so multi-section modals (with inner cards/sub-panels) are captured as a whole.
    static func bestModal(containing point: CGPoint, in modals: [DetectedModal]) -> DetectedModal? {
        let hits = modals.filter { $0.rect.contains(point) }
        guard !hits.isEmpty else { return nil }
        guard hits.count > 1 else { return hits[0] }

        // If one hit encloses another hit (both valid 4-sided bordered boxes), prefer the outer container.
        // Never let a weak Vision/scrim fallback override a strong verified border-detected modal.
        let outerCandidates = hits.filter { outer in
            !hits.contains { other in
                guard other.rect != outer.rect else { return false }
                guard other.score >= outer.score - 1.5, other.score >= 5.0 || outer.score < 5.0 else { return false }
                let otherArea = other.rect.width * other.rect.height
                let outerArea = outer.rect.width * outer.rect.height
                guard otherArea > outerArea * 1.15 else { return false }
                let inter = outer.rect.intersection(other.rect)
                guard !inter.isNull else { return false }
                return (inter.width * inter.height) / max(1, outerArea) >= 0.85
            }
        }
        let pool = outerCandidates.isEmpty ? hits : outerCandidates
        return pool.max { a, b in
            let areaA = a.rect.width * a.rect.height
            let areaB = b.rect.width * b.rect.height
            if abs(a.score - b.score) > 1.2 {
                return a.score < b.score
            }
            return areaA < areaB
        }
    }

    /// Masks the image to a crisp rounded rectangle matching the detected modal corners.
    static func applyRoundedMask(to image: NSImage, cornerRadius: CGFloat) -> NSImage {
        guard cornerRadius > 0.5,
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return image
        }
        let pxW = cgImage.width
        let pxH = cgImage.height
        let logicalW = max(1, image.size.width)
        let scale = CGFloat(pxW) / logicalW
        let r = min(cornerRadius * scale, min(CGFloat(pxW), CGFloat(pxH)) * 0.5)

        let colorSpace = cgImage.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: pxW,
            height: pxH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return image
        }
        let rect = CGRect(x: 0, y: 0, width: pxW, height: pxH)
        ctx.clear(rect)
        let path = CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
        ctx.addPath(path)
        ctx.clip()
        ctx.draw(cgImage, in: rect)

        guard let outCG = ctx.makeImage() else { return image }
        return NSImage(cgImage: outCG, size: NSSize(width: outCG.width, height: outCG.height))
    }

    private static func iou(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let inter = a.intersection(b)
        guard !inter.isNull, inter.width > 0, inter.height > 0 else { return 0 }
        let interArea = inter.width * inter.height
        let unionArea = (a.width * a.height) + (b.width * b.height) - interArea
        guard unionArea > 0 else { return 0 }
        return interArea / unionArea
    }

    // MARK: - Luminance Helper

    private static func extractLuminance(from image: CGImage, width w: Int, height h: Int) -> [UInt8]? {
        var gray = [UInt8](repeating: 0, count: w * h)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: &gray,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return nil
        }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return gray
    }

    // MARK: - Primary: Continuous 4-Sided Border Rectangle Detector

    private static func detectBorderRectangles(
        in image: CGImage,
        windowFrame: CGRect,
        scaleX: CGFloat,
        scaleY: CGFloat
    ) -> [(rect: CGRect, score: Double)] {
        let maxDim: CGFloat = 480
        let imgW = CGFloat(image.width)
        let imgH = CGFloat(image.height)
        let downScale = min(1.0, maxDim / max(imgW, imgH))
        let w = max(64, Int((imgW * downScale).rounded()))
        let h = max(64, Int((imgH * downScale).rounded()))
        guard let lum = extractLuminance(from: image, width: w, height: h) else {
            return []
        }

        // Compute directional edge strength (combines gradient + 1px border ridge peakness).
        var edgeH = [Float](repeating: 0, count: w * h) // horizontal lines (diff in y)
        var edgeV = [Float](repeating: 0, count: w * h) // vertical lines (diff in x)

        for y in 2..<(h - 2) {
            let row = y * w
            for x in 2..<(w - 2) {
                let c = Float(lum[row + x])
                let gradY = abs(c - Float(lum[(y - 1) * w + x]))
                let ridgeY = abs(c - 0.5 * (Float(lum[(y - 2) * w + x]) + Float(lum[(y + 2) * w + x])))
                edgeH[row + x] = max(gradY, ridgeY * 1.15)

                let gradX = abs(c - Float(lum[row + (x - 1)]))
                let ridgeX = abs(c - 0.5 * (Float(lum[row + (x - 2)]) + Float(lum[row + (x + 2)])))
                edgeV[row + x] = max(gradX, ridgeX * 1.15)
            }
        }

        let edgeThreshold: Float = 10.5
        let minHorizSpan = max(24, Int(Float(w) * 0.22))
        let minVertSpan = max(20, Int(Float(h) * 0.20))

        struct LineSegment {
            let pos: Int
            let start: Int
            let end: Int
            let strength: Float
            var length: Int { end - start + 1 }
        }

        // Find strong horizontal line segments (allowing tiny gaps <= 5px).
        var horizLines: [LineSegment] = []
        for y in 2..<(h - 2) {
            let row = y * w
            var x = 2
            while x < w - 2 {
                if edgeH[row + x] >= edgeThreshold {
                    let start = x
                    var sum: Float = 0
                    var count = 0
                    var gap = 0
                    var lastHit = x
                    while x < w - 2 {
                        let e = edgeH[row + x]
                        if e >= edgeThreshold {
                            sum += e
                            count += 1
                            lastHit = x
                            gap = 0
                        } else {
                            gap += 1
                            if gap > 5 { break }
                        }
                        x += 1
                    }
                    let len = lastHit - start + 1
                    if len >= minHorizSpan && count >= Int(Float(len) * 0.60) {
                        horizLines.append(LineSegment(pos: y, start: start, end: lastHit, strength: sum / Float(count)))
                    }
                } else {
                    x += 1
                }
            }
        }

        // Find strong vertical line segments (allowing tiny gaps <= 5px).
        var vertLines: [LineSegment] = []
        for x in 2..<(w - 2) {
            var y = 2
            while y < h - 2 {
                if edgeV[y * w + x] >= edgeThreshold {
                    let start = y
                    var sum: Float = 0
                    var count = 0
                    var gap = 0
                    var lastHit = y
                    while y < h - 2 {
                        let e = edgeV[y * w + x]
                        if e >= edgeThreshold {
                            sum += e
                            count += 1
                            lastHit = y
                            gap = 0
                        } else {
                            gap += 1
                            if gap > 5 { break }
                        }
                        y += 1
                    }
                    let len = lastHit - start + 1
                    if len >= minVertSpan && count >= Int(Float(len) * 0.60) {
                        vertLines.append(LineSegment(pos: x, start: start, end: lastHit, strength: sum / Float(count)))
                    }
                } else {
                    y += 1
                }
            }
        }

        // Collapse nearby parallel lines (within 3px) keeping the strongest.
        func collapseHoriz(_ lines: [LineSegment]) -> [LineSegment] {
            let sorted = lines.sorted { $0.pos < $1.pos }
            var out: [LineSegment] = []
            for l in sorted {
                if let last = out.last, abs(l.pos - last.pos) <= 3,
                   min(l.end, last.end) - max(l.start, last.start) > min(l.length, last.length) / 2 {
                    if l.length * Int(l.strength) > last.length * Int(last.strength) {
                        out[out.count - 1] = l
                    }
                } else {
                    out.append(l)
                }
            }
            return out
        }

        func collapseVert(_ lines: [LineSegment]) -> [LineSegment] {
            let sorted = lines.sorted { $0.pos < $1.pos }
            var out: [LineSegment] = []
            for l in sorted {
                if let last = out.last, abs(l.pos - last.pos) <= 3,
                   min(l.end, last.end) - max(l.start, last.start) > min(l.length, last.length) / 2 {
                    if l.length * Int(l.strength) > last.length * Int(last.strength) {
                        out[out.count - 1] = l
                    }
                } else {
                    out.append(l)
                }
            }
            return out
        }

        // Keep top candidate lines to stay fast (worst case O(H^2 * V^2) bounded tightly).
        let topH = Array(collapseHoriz(horizLines).sorted { $0.length > $1.length }.prefix(36))
        let topV = Array(collapseVert(vertLines).sorted { $0.length > $1.length }.prefix(36))

        guard topH.count >= 2, topV.count >= 2 else { return [] }

        func horizCoverage(y: Int, x0: Int, x1: Int) -> Double {
            let inset = max(4, Int(CGFloat(x1 - x0) * 0.08))
            let s = max(2, x0 + inset)
            let e = min(w - 3, x1 - inset)
            guard e > s else { return 0 }
            var hits = 0
            let total = e - s + 1
            for x in s...e {
                let m = max(edgeH[(y - 1) * w + x], max(edgeH[y * w + x], edgeH[(y + 1) * w + x]))
                if m >= edgeThreshold * 0.85 { hits += 1 }
            }
            return Double(hits) / Double(total)
        }

        func vertCoverage(x: Int, y0: Int, y1: Int) -> Double {
            let inset = max(4, Int(CGFloat(y1 - y0) * 0.08))
            let s = max(2, y0 + inset)
            let e = min(h - 3, y1 - inset)
            guard e > s else { return 0 }
            var hits = 0
            let total = e - s + 1
            for y in s...e {
                let m = max(edgeV[y * w + (x - 1)], max(edgeV[y * w + x], edgeV[y * w + (x + 1)]))
                if m >= edgeThreshold * 0.85 { hits += 1 }
            }
            return Double(hits) / Double(total)
        }

        var results: [(rect: CGRect, score: Double)] = []
        let minBoxW = max(24, Int(CGFloat(w) * 0.18))
        let minBoxH = max(20, Int(CGFloat(h) * 0.16))

        let sortedH = topH.sorted { $0.pos < $1.pos }
        let sortedV = topV.sorted { $0.pos < $1.pos }

        for i in 0..<(sortedH.count - 1) {
            let top = sortedH[i]
            for j in (i + 1)..<sortedH.count {
                let bottom = sortedH[j]
                let bh = bottom.pos - top.pos
                if bh < minBoxH { continue }

                let hOverlapStart = max(top.start, bottom.start)
                let hOverlapEnd = min(top.end, bottom.end)
                if hOverlapEnd - hOverlapStart < minBoxW { continue }

                for m in 0..<(sortedV.count - 1) {
                    let left = sortedV[m]
                    if left.pos > hOverlapStart + 18 { continue }
                    if left.pos < hOverlapStart - 12 { continue }
                    if left.start > top.pos + 24 || left.end < bottom.pos - 28 { continue }

                    for n in (m + 1)..<sortedV.count {
                        let right = sortedV[n]
                        let bw = right.pos - left.pos
                        if bw < minBoxW { continue }
                        if right.pos < hOverlapEnd - 18 || right.pos > hOverlapEnd + 12 { continue }
                        if right.start > top.pos + 24 || right.end < bottom.pos - 28 { continue }

                        // Skip full-window outer frame
                        let wRatio = Double(bw) / Double(w)
                        let hRatio = Double(bh) / Double(h)
                        if wRatio > 0.985 && hRatio > 0.985 { continue }

                        let cTop = horizCoverage(y: top.pos, x0: left.pos, x1: right.pos)
                        let cBot = horizCoverage(y: bottom.pos, x0: left.pos, x1: right.pos)
                        let cLeft = vertCoverage(x: left.pos, y0: top.pos, y1: bottom.pos)
                        let cRight = vertCoverage(x: right.pos, y0: top.pos, y1: bottom.pos)

                        let minSide = min(min(cTop, cBot), min(cLeft, cRight))
                        let avgSide = 0.25 * (cTop + cBot + cLeft + cRight)
                        guard minSide >= 0.68, avgSide >= 0.78 else { continue }

                        // Prefer crisp 1px borders whose corners tightly match top/bottom horizontal spans.
                        let leftOvershoot = Double(max(0, hOverlapStart - left.pos))
                        let rightOvershoot = Double(max(0, right.pos - hOverlapEnd))
                        let overshootPenalty = (leftOvershoot + rightOvershoot) * 0.04
                        let sharpnessBonus = Double(min(left.strength, right.strength)) / 120.0

                        // Map back to global CG coordinates.
                        let pxMinX = CGFloat(left.pos) / downScale
                        let pxMinY = CGFloat(top.pos) / downScale
                        let pxW = CGFloat(bw) / downScale
                        let pxH = CGFloat(bh) / downScale

                        let globalRect = CGRect(
                            x: windowFrame.minX + pxMinX * scaleX,
                            y: windowFrame.minY + pxMinY * scaleY,
                            width: pxW * scaleX,
                            height: pxH * scaleY
                        )
                        // Score strongly rewards complete 4-sided sharp borders aligned at corners.
                        let areaRatio = wRatio * hRatio
                        let score = avgSide * 1.6 + minSide * 0.9 + sharpnessBonus + min(0.25, areaRatio * 0.3) - overshootPenalty
                        results.append((globalRect, score))
                    }
                }
            }
        }

        return results.sorted { $0.score > $1.score }
    }

    // MARK: - Full-Resolution 1px Border Snapping

    private static func snapRectToBorders(_ pxRect: CGRect, in image: CGImage, searchRadiusPx: Int) -> CGRect {
        let w = image.width
        let h = image.height
        guard w > 16, h > 16 else { return pxRect }

        // Extract full-res luminance once for fast exact snapping.
        guard let lum = extractLuminance(from: image, width: w, height: h) else {
            return pxRect
        }

        let x0 = max(2, min(w - 3, Int(pxRect.minX.rounded())))
        let x1 = max(x0 + 10, min(w - 3, Int(pxRect.maxX.rounded())))
        let y0 = max(2, min(h - 3, Int(pxRect.minY.rounded())))
        let y1 = max(y0 + 10, min(h - 3, Int(pxRect.maxY.rounded())))

        let midX0 = x0 + max(4, (x1 - x0) / 6)
        let midX1 = x1 - max(4, (x1 - x0) / 6)
        let midY0 = y0 + max(4, (y1 - y0) / 6)
        let midY1 = y1 - max(4, (y1 - y0) / 6)
        let stepX = max(1, (midX1 - midX0) / 140)
        let stepY = max(1, (midY1 - midY0) / 140)

        func rowEdgeScore(_ y: Int) -> Float {
            guard y >= 2, y < h - 2 else { return 0 }
            let row = y * w
            var total: Float = 0
            var count: Float = 0
            var x = midX0
            while x <= midX1 {
                let c = Float(lum[row + x])
                let grad = abs(c - Float(lum[(y - 1) * w + x]))
                let ridge = abs(c - 0.5 * (Float(lum[(y - 2) * w + x]) + Float(lum[(y + 2) * w + x])))
                total += max(grad, ridge * 1.15)
                count += 1
                x += stepX
            }
            return count > 0 ? total / count : 0
        }

        func colEdgeScore(_ x: Int) -> Float {
            guard x >= 2, x < w - 2 else { return 0 }
            var total: Float = 0
            var count: Float = 0
            var y = midY0
            while y <= midY1 {
                let row = y * w
                let c = Float(lum[row + x])
                let grad = abs(c - Float(lum[row + (x - 1)]))
                let ridge = abs(c - 0.5 * (Float(lum[row + (x - 2)]) + Float(lum[row + (x + 2)])))
                total += max(grad, ridge * 1.15)
                count += 1
                y += stepY
            }
            return count > 0 ? total / count : 0
        }

        func bestInRange(_ center: Int, maxVal: Int, scoreFn: (Int) -> Float) -> Int {
            let lo = max(2, center - searchRadiusPx)
            let hi = min(maxVal - 3, center + searchRadiusPx)
            var bestPos = center
            var bestScore: Float = -1
            for p in lo...hi {
                let s = scoreFn(p)
                if s > bestScore {
                    bestScore = s
                    bestPos = p
                }
            }
            return bestScore >= 6.0 ? bestPos : center
        }

        let snappedTop = bestInRange(y0, maxVal: h, scoreFn: rowEdgeScore)
        let snappedBottom = bestInRange(y1, maxVal: h, scoreFn: rowEdgeScore)
        let snappedLeft = bestInRange(x0, maxVal: w, scoreFn: colEdgeScore)
        let snappedRight = bestInRange(x1, maxVal: w, scoreFn: colEdgeScore)

        guard snappedRight > snappedLeft + 16, snappedBottom > snappedTop + 16 else {
            return pxRect
        }

        // Trim any stray blurred backdrop outside the modal's top/bottom horizontal border lines.
        let topRow = snappedTop * w
        let botRow = snappedBottom * w
        let edgeThr: Float = 10.0
        func hasHorizBorder(at x: Int) -> Bool {
            guard x >= 2, x < w - 2 else { return false }
            let ct = Float(lum[topRow + x])
            let gt = abs(ct - Float(lum[max(0, snappedTop - 1) * w + x]))
            let rt = abs(ct - 0.5 * (Float(lum[max(0, snappedTop - 2) * w + x]) + Float(lum[min(h - 1, snappedTop + 2) * w + x])))
            let cb = Float(lum[botRow + x])
            let gb = abs(cb - Float(lum[max(0, snappedBottom - 1) * w + x]))
            let rb = abs(cb - 0.5 * (Float(lum[max(0, snappedBottom - 2) * w + x]) + Float(lum[min(h - 1, snappedBottom + 2) * w + x])))
            return max(gt, rt * 1.15) >= edgeThr || max(gb, rb * 1.15) >= edgeThr
        }

        var finalLeft = snappedLeft
        var finalRight = snappedRight
        let maxTrim = min((snappedRight - snappedLeft) / 6, max(12, searchRadiusPx * 2))
        // If the snapped left edge has no horizontal border near it, tighten inward to the true vertical border.
        let checkSpan = max(4, maxTrim / 3)
        var leftHits = 0
        for dx in 0..<checkSpan {
            if hasHorizBorder(at: snappedLeft + dx) { leftHits += 1 }
        }
        if leftHits == 0 {
            var bestX = snappedLeft
            var bestScore: Float = -1
            for x in (snappedLeft + 1)...min(snappedRight - 16, snappedLeft + maxTrim) {
                let s = colEdgeScore(x)
                if s > bestScore {
                    bestScore = s
                    bestX = x
                }
            }
            if bestScore >= 8.0 { finalLeft = bestX }
        }

        var rightHits = 0
        for dx in 0..<checkSpan {
            if hasHorizBorder(at: snappedRight - dx) { rightHits += 1 }
        }
        if rightHits == 0 {
            var bestX = snappedRight
            var bestScore: Float = -1
            for x in max(snappedLeft + 16, snappedRight - maxTrim)..<snappedRight {
                let s = colEdgeScore(x)
                if s > bestScore {
                    bestScore = s
                    bestX = x
                }
            }
            if bestScore >= 8.0 { finalRight = bestX }
        }

        // Expand outward by 1px on max edges so the outer 1px border itself is completely included.
        return CGRect(
            x: CGFloat(max(0, finalLeft - 1)),
            y: CGFloat(max(0, snappedTop - 1)),
            width: CGFloat(min(w, finalRight + 2) - max(0, finalLeft - 1)),
            height: CGFloat(min(h, snappedBottom + 2) - max(0, snappedTop - 1))
        )
    }

    /// If the bottom or top horizontal border continues past `pxRect.minX` or `pxRect.maxX`
    /// (common when an internal scrollbar/divider edge tricked the left or right edge),
    /// extend the side edge outward to the real outer vertical border.
    private static func extendSidesAlongHorizBorders(
        _ pxRect: CGRect,
        in image: CGImage,
        pixelScale: CGFloat
    ) -> CGRect {
        let w = image.width
        let h = image.height
        guard w > 32, h > 32,
              let lum = extractLuminance(from: image, width: w, height: h) else {
            return pxRect
        }

        let topY = max(2, min(h - 3, Int(pxRect.minY.rounded()) + 1))
        let botY = max(topY + 20, min(h - 3, Int(pxRect.maxY.rounded()) - 1))
        let startLeft = max(2, min(w - 3, Int(pxRect.minX.rounded()) + 1))
        let startRight = max(startLeft + 20, min(w - 3, Int(pxRect.maxX.rounded()) - 1))
        let edgeThr: Float = 8.0
        let maxGap = max(6, Int((8 * pixelScale).rounded()))
        let maxExtend = Int((120 * pixelScale).rounded())

        func hasHorizEdge(baseY: Int, x: Int) -> Bool {
            var best: Float = 0
            for dy in -2...2 {
                let y = baseY + dy
                guard y >= 2, y < h - 2 else { continue }
                let c = Float(lum[y * w + x])
                let g = abs(c - Float(lum[(y - 1) * w + x]))
                let r = abs(c - 0.5 * (Float(lum[(y - 2) * w + x]) + Float(lum[(y + 2) * w + x])))
                best = max(best, max(g, r * 1.15))
            }
            return best >= edgeThr
        }

        func colEdgeScore(_ x: Int) -> Float {
            guard x >= 2, x < w - 2 else { return 0 }
            let midY0 = topY + max(4, (botY - topY) / 8)
            let midY1 = botY - max(4, (botY - topY) / 8)
            let stepY = max(1, (midY1 - midY0) / 120)
            var total: Float = 0
            var hits = 0
            var count = 0
            var y = midY0
            while y <= midY1 {
                let row = y * w
                let c = Float(lum[row + x])
                let g = abs(c - Float(lum[row + (x - 1)]))
                let r = abs(c - 0.5 * (Float(lum[row + (x - 2)]) + Float(lum[row + (x + 2)])))
                let s = max(g, r * 1.15)
                total += s
                if s >= 7.0 { hits += 1 }
                count += 1
                y += stepY
            }
            guard count > 0 else { return 0 }
            let cov = Float(hits) / Float(count)
            return cov >= 0.45 ? (total / Float(count)) * cov : 0
        }

        var finalLeft = startLeft
        var finalRight = startRight

        // Extend right if the bottom OR top border clearly continues to the right.
        var lastRightX = startRight
        var gap = 0
        let rightLimit = min(w - 3, startRight + maxExtend)
        if startRight + 1 < rightLimit {
            for x in (startRight + 1)...rightLimit {
                if hasHorizEdge(baseY: botY, x: x) || hasHorizEdge(baseY: topY, x: x) {
                    lastRightX = x
                    gap = 0
                } else {
                    gap += 1
                    if gap > maxGap { break }
                }
            }
        }
        if lastRightX - startRight >= Int(12 * pixelScale) {
            let s0 = max(startRight + Int(8 * pixelScale), lastRightX - Int(18 * pixelScale))
            let s1 = min(w - 3, lastRightX + Int(24 * pixelScale))
            if s1 > s0 {
                var bestX = startRight
                var bestScore: Float = 0
                for x in s0...s1 {
                    let s = colEdgeScore(x)
                    if s > bestScore {
                        bestScore = s
                        bestX = x
                    }
                }
                if bestScore > 0 { finalRight = bestX }
            }
        }

        // Extend left if the bottom OR top border clearly continues to the left.
        var lastLeftX = startLeft
        gap = 0
        let leftLimit = max(2, startLeft - maxExtend)
        if startLeft - 1 > leftLimit {
            for x in stride(from: startLeft - 1, through: leftLimit, by: -1) {
                if hasHorizEdge(baseY: botY, x: x) || hasHorizEdge(baseY: topY, x: x) {
                    lastLeftX = x
                    gap = 0
                } else {
                    gap += 1
                    if gap > maxGap { break }
                }
            }
        }
        if startLeft - lastLeftX >= Int(12 * pixelScale) {
            let s1 = min(startLeft - Int(8 * pixelScale), lastLeftX + Int(18 * pixelScale))
            let s0 = max(2, lastLeftX - Int(24 * pixelScale))
            if s1 > s0 {
                var bestX = startLeft
                var bestScore: Float = 0
                for x in s0...s1 {
                    let s = colEdgeScore(x)
                    if s > bestScore {
                        bestScore = s
                        bestX = x
                    }
                }
                if bestScore > 0 { finalLeft = bestX }
            }
        }

        let x0 = CGFloat(max(0, finalLeft - 1))
        let x1 = CGFloat(min(w, finalRight + 2))
        return CGRect(x: x0, y: pxRect.minY, width: max(pxRect.width, x1 - x0), height: pxRect.height)
    }

    /// If both the left and right outer borders continue upward past `pxRect.minY`
    /// (common when a modal header divider line tricked the top edge),
    /// extend `minY` up to the real top border of the modal.
    private static func extendTopAlongSideBorders(
        _ pxRect: CGRect,
        in image: CGImage,
        pixelScale: CGFloat
    ) -> CGRect {
        let w = image.width
        let h = image.height
        guard w > 32, h > 32,
              let lum = extractLuminance(from: image, width: w, height: h) else {
            return pxRect
        }

        let leftX = max(2, min(w - 3, Int(pxRect.minX.rounded()) + 1))
        let rightX = max(leftX + 20, min(w - 3, Int(pxRect.maxX.rounded()) - 1))
        let startY = max(2, min(h - 3, Int(pxRect.minY.rounded()) + 1))
        guard startY > Int(20 * pixelScale) else { return pxRect }

        let edgeThr: Float = 8.0
        let maxGap = max(8, Int((12 * pixelScale).rounded()))

        func hasVertEdge(baseX: Int, y: Int) -> Bool {
            let row = y * w
            var best: Float = 0
            for dx in -4...4 {
                let x = baseX + dx
                guard x >= 2, x < w - 2 else { continue }
                let c = Float(lum[row + x])
                let g = abs(c - Float(lum[row + (x - 1)]))
                let r = abs(c - 0.5 * (Float(lum[row + (x - 2)]) + Float(lum[row + (x + 2)])))
                best = max(best, max(g, r * 1.15))
            }
            return best >= edgeThr
        }

        var lastBothY = startY
        var gap = 0
        for y in stride(from: startY - 1, through: 2, by: -1) {
            if hasVertEdge(baseX: leftX, y: y) && hasVertEdge(baseX: rightX, y: y) {
                lastBothY = y
                gap = 0
            } else {
                gap += 1
                if gap > maxGap { break }
            }
        }

        // Only extend if both side borders clearly continue well above the current top.
        guard startY - lastBothY >= Int(20 * pixelScale) else { return pxRect }

        let searchBot = min(startY - Int(14 * pixelScale), lastBothY + Int(18 * pixelScale))
        let searchTop = max(2, lastBothY - Int(26 * pixelScale))
        guard searchBot > searchTop else { return pxRect }

        let midX0 = leftX + max(8, (rightX - leftX) / 8)
        let midX1 = rightX - max(8, (rightX - leftX) / 8)
        let stepX = max(1, (midX1 - midX0) / 140)

        var bestY = lastBothY
        var bestScore: Float = -1
        for y in searchTop...searchBot {
            let row = y * w
            var total: Float = 0
            var hits = 0
            var count = 0
            var x = midX0
            while x <= midX1 {
                let c = Float(lum[row + x])
                let g = abs(c - Float(lum[(y - 1) * w + x]))
                let r = abs(c - 0.5 * (Float(lum[(y - 2) * w + x]) + Float(lum[(y + 2) * w + x])))
                let s = max(g, r * 1.15)
                total += s
                if s >= 7.0 { hits += 1 }
                count += 1
                x += stepX
            }
            guard count > 0 else { continue }
            let coverage = Float(hits) / Float(count)
            let score = (total / Float(count)) * coverage
            if coverage >= 0.55 && score > bestScore {
                bestScore = score
                bestY = y
            }
        }

        let finalTop = max(0, bestY - 1)
        return CGRect(
            x: pxRect.minX,
            y: CGFloat(finalTop),
            width: pxRect.width,
            height: pxRect.maxY - CGFloat(finalTop)
        )
    }

    /// If both the left and right outer borders continue downward past `pxRect.maxY`
    /// (common in multi-section modals where an inner card/input border tricked the bottom edge),
    /// extend `maxY` down to the real bottom border of the modal.
    private static func extendBottomAlongSideBorders(
        _ pxRect: CGRect,
        in image: CGImage,
        pixelScale: CGFloat
    ) -> CGRect {
        let w = image.width
        let h = image.height
        guard w > 32, h > 32,
              let lum = extractLuminance(from: image, width: w, height: h) else {
            return pxRect
        }

        let leftX = max(2, min(w - 3, Int(pxRect.minX.rounded()) + 1))
        let rightX = max(leftX + 20, min(w - 3, Int(pxRect.maxX.rounded()) - 1))
        let startY = max(2, min(h - 3, Int(pxRect.maxY.rounded()) - 1))
        guard startY < h - Int(24 * pixelScale) else { return pxRect }

        let edgeThr: Float = 8.0
        let maxGap = max(8, Int((12 * pixelScale).rounded()))

        func hasVertEdge(baseX: Int, y: Int) -> Bool {
            let row = y * w
            var best: Float = 0
            for dx in -4...4 {
                let x = baseX + dx
                guard x >= 2, x < w - 2 else { continue }
                let c = Float(lum[row + x])
                let g = abs(c - Float(lum[row + (x - 1)]))
                let r = abs(c - 0.5 * (Float(lum[row + (x - 2)]) + Float(lum[row + (x + 2)])))
                best = max(best, max(g, r * 1.15))
            }
            return best >= edgeThr
        }

        var lastBothY = startY
        var gap = 0
        for y in (startY + 1)..<(h - 2) {
            if hasVertEdge(baseX: leftX, y: y) && hasVertEdge(baseX: rightX, y: y) {
                lastBothY = y
                gap = 0
            } else {
                gap += 1
                if gap > maxGap { break }
            }
        }

        // Only extend if both side borders clearly continue well below the current bottom.
        guard lastBothY - startY >= Int(28 * pixelScale) else { return pxRect }

        // Look for the strongest full-width horizontal border near the bottom end of the continuing side borders.
        let searchTop = max(startY + Int(20 * pixelScale), lastBothY - Int(18 * pixelScale))
        let searchBot = min(h - 3, lastBothY + Int(26 * pixelScale))
        guard searchBot > searchTop else { return pxRect }

        let midX0 = leftX + max(8, (rightX - leftX) / 8)
        let midX1 = rightX - max(8, (rightX - leftX) / 8)
        let stepX = max(1, (midX1 - midX0) / 140)

        var bestY = lastBothY
        var bestScore: Float = -1
        for y in searchTop...searchBot {
            let row = y * w
            var total: Float = 0
            var hits = 0
            var count = 0
            var x = midX0
            while x <= midX1 {
                let c = Float(lum[row + x])
                let g = abs(c - Float(lum[(y - 1) * w + x]))
                let r = abs(c - 0.5 * (Float(lum[(y - 2) * w + x]) + Float(lum[(y + 2) * w + x])))
                let s = max(g, r * 1.15)
                total += s
                if s >= 7.0 { hits += 1 }
                count += 1
                x += stepX
            }
            guard count > 0 else { continue }
            let coverage = Float(hits) / Float(count)
            let score = (total / Float(count)) * coverage
            if coverage >= 0.55 && score > bestScore {
                bestScore = score
                bestY = y
            }
        }

        let finalBottom = min(h, bestY + 2)
        return CGRect(
            x: pxRect.minX,
            y: pxRect.minY,
            width: pxRect.width,
            height: CGFloat(finalBottom) - pxRect.minY
        )
    }

    private static func evaluateFullResBorderCoverage(_ pxRect: CGRect, in image: CGImage) -> Double {
        let w = image.width
        let h = image.height
        guard let lum = extractLuminance(from: image, width: w, height: h) else { return 0 }

        let x0 = max(2, min(w - 3, Int(pxRect.minX.rounded())))
        let x1 = max(x0 + 10, min(w - 3, Int(pxRect.maxX.rounded())))
        let y0 = max(2, min(h - 3, Int(pxRect.minY.rounded())))
        let y1 = max(y0 + 10, min(h - 3, Int(pxRect.maxY.rounded())))

        let midX0 = x0 + max(4, (x1 - x0) / 8)
        let midX1 = x1 - max(4, (x1 - x0) / 8)
        let midY0 = y0 + max(4, (y1 - y0) / 8)
        let midY1 = y1 - max(4, (y1 - y0) / 8)
        let stepX = max(1, (midX1 - midX0) / 100)
        let stepY = max(1, (midY1 - midY0) / 100)
        let thr: Float = 9.0

        func horizCov(_ baseY: Int) -> Double {
            var hits = 0, total = 0
            var x = midX0
            while x <= midX1 {
                var best: Float = 0
                for dy in -2...2 {
                    let y = baseY + dy
                    guard y >= 2, y < h - 2 else { continue }
                    let c = Float(lum[y * w + x])
                    let g = abs(c - Float(lum[(y - 1) * w + x]))
                    let r = abs(c - 0.5 * (Float(lum[(y - 2) * w + x]) + Float(lum[(y + 2) * w + x])))
                    best = max(best, max(g, r * 1.15))
                }
                if best >= thr { hits += 1 }
                total += 1
                x += stepX
            }
            return total > 0 ? Double(hits) / Double(total) : 0
        }

        func vertCov(_ baseX: Int) -> Double {
            var hits = 0, total = 0
            var y = midY0
            while y <= midY1 {
                var best: Float = 0
                for dx in -2...2 {
                    let x = baseX + dx
                    guard x >= 2, x < w - 2 else { continue }
                    let c = Float(lum[y * w + x])
                    let g = abs(c - Float(lum[y * w + (x - 1)]))
                    let r = abs(c - 0.5 * (Float(lum[y * w + (x - 2)]) + Float(lum[y * w + (x + 2)])))
                    best = max(best, max(g, r * 1.15))
                }
                if best >= thr { hits += 1 }
                total += 1
                y += stepY
            }
            return total > 0 ? Double(hits) / Double(total) : 0
        }

        let t = horizCov(y0)
        let b = horizCov(y1)
        let l = vertCov(x0)
        let r = vertCov(x1)
        return 0.25 * (t + b + l + r)
    }

    // MARK: - Corner Radius Estimation

    private static func estimateCornerRadius(for pxRect: CGRect, in image: CGImage, pixelScale: CGFloat) -> CGFloat {
        let w = image.width
        let h = image.height
        guard let lum = extractLuminance(from: image, width: w, height: h) else {
            return 0
        }

        let x0 = max(1, min(w - 2, Int(pxRect.minX.rounded())))
        let x1 = max(x0 + 16, min(w - 2, Int(pxRect.maxX.rounded()) - 1))
        let y0 = max(1, min(h - 2, Int(pxRect.minY.rounded())))
        let y1 = max(y0 + 16, min(h - 2, Int(pxRect.maxY.rounded()) - 1))
        let maxSearch = min(Int(36 * pixelScale), min(x1 - x0, y1 - y0) / 4)
        guard maxSearch >= 4 else { return 0 }

        func measureDiagonal(startX: Int, startY: Int, dirX: Int, dirY: Int) -> CGFloat? {
            // Sample outer corner luminance baseline
            let base = Float(lum[startY * w + startX])
            for d in 1...maxSearch {
                let cx = startX + dirX * d
                let cy = startY + dirY * d
                guard cx >= 1, cx < w - 1, cy >= 1, cy < h - 1 else { break }
                let val = Float(lum[cy * w + cx])
                let prev = Float(lum[(cy - dirY) * w + (cx - dirX)])
                if abs(val - prev) >= 14.0 || abs(val - base) >= 18.0 {
                    // For a rounded corner of radius r, diagonal distance from bounding box corner
                    // to the arc is d = r * (1 - 1/sqrt(2)) => r = d / 0.29289 ≈ d * 3.414
                    return CGFloat(d) * 3.414
                }
            }
            return nil
        }

        var samples: [CGFloat] = []
        if let tl = measureDiagonal(startX: x0, startY: y0, dirX: 1, dirY: 1) { samples.append(tl) }
        if let tr = measureDiagonal(startX: x1, startY: y0, dirX: -1, dirY: 1) { samples.append(tr) }
        if let bl = measureDiagonal(startX: x0, startY: y1, dirX: 1, dirY: -1) { samples.append(bl) }
        if let br = measureDiagonal(startX: x1, startY: y1, dirX: -1, dirY: -1) { samples.append(br) }

        guard samples.count >= 2 else { return 0 }
        samples.sort()
        let median = samples[samples.count / 2]
        return median >= 3.0 * pixelScale ? median : 0
    }

    // MARK: - Secondary: Vision Rectangle Detector

    private static func detectVisionRectangles(in image: CGImage, windowFrame: CGRect) -> [CGRect] {
        let request = VNDetectRectanglesRequest()
        request.maximumObservations = 10
        request.minimumConfidence = 0.55
        request.minimumAspectRatio = 0.25
        request.maximumAspectRatio = 1.0
        request.minimumSize = 0.14
        request.quadratureTolerance = 10

        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }

        guard let results = request.results, !results.isEmpty else { return [] }
        return results.compactMap { obs in
            let bb = obs.boundingBox
            let x = windowFrame.minX + bb.minX * windowFrame.width
            let y = windowFrame.minY + (1.0 - bb.maxY) * windowFrame.height
            let w = bb.width * windowFrame.width
            let h = bb.height * windowFrame.height
            return CGRect(x: x.rounded(), y: y.rounded(), width: w.rounded(), height: h.rounded())
        }
    }

    // MARK: - Fallback: Dimmed-Backdrop / Scrim Contrast Detector

    private static func detectScrimModals(
        in image: CGImage,
        windowFrame: CGRect,
        scaleX: CGFloat,
        scaleY: CGFloat
    ) -> [CGRect]? {
        let maxDim: CGFloat = 320
        let imgW = CGFloat(image.width)
        let imgH = CGFloat(image.height)
        let downScale = min(1.0, maxDim / max(imgW, imgH))
        let w = max(32, Int((imgW * downScale).rounded()))
        let h = max(32, Int((imgH * downScale).rounded()))

        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixels,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))

        let topSkip = max(4, Int(CGFloat(h) * 0.14))
        let bottomMargin = max(2, Int(CGFloat(h) * 0.04))
        let sideMargin = max(2, Int(CGFloat(w) * 0.03))
        let band = max(2, min(6, min(w, h) / 40))

        var samplesR: [Int] = []
        var samplesG: [Int] = []
        var samplesB: [Int] = []
        samplesR.reserveCapacity((w + h) * band)
        samplesG.reserveCapacity((w + h) * band)
        samplesB.reserveCapacity((w + h) * band)

        func addSample(_ x: Int, _ y: Int) {
            guard x >= 0, x < w, y >= 0, y < h else { return }
            let i = (y * w + x) * 4
            samplesR.append(Int(pixels[i]))
            samplesG.append(Int(pixels[i + 1]))
            samplesB.append(Int(pixels[i + 2]))
        }

        for y in stride(from: topSkip, to: max(topSkip + 1, h - bottomMargin), by: 2) {
            for dx in 0..<band {
                addSample(sideMargin + dx, y)
                addSample(w - 1 - sideMargin - dx, y)
            }
        }
        for x in stride(from: sideMargin, to: max(sideMargin + 1, w - sideMargin), by: 2) {
            for dy in 0..<band {
                addSample(x, h - 1 - bottomMargin - dy)
            }
        }

        guard samplesR.count >= 24 else { return nil }
        samplesR.sort()
        samplesG.sort()
        samplesB.sort()
        let mid = samplesR.count / 2
        let bgR = samplesR[mid]
        let bgG = samplesG[mid]
        let bgB = samplesB[mid]

        var nearCount = 0
        for i in 0..<samplesR.count {
            let d = abs(samplesR[i] - bgR) + abs(samplesG[i] - bgG) + abs(samplesB[i] - bgB)
            if d <= 42 { nearCount += 1 }
        }
        let uniformity = Double(nearCount) / Double(samplesR.count)
        guard uniformity >= 0.68 else { return nil }

        let threshold = 34
        var mask = [Bool](repeating: false, count: w * h)
        for y in topSkip..<h {
            for x in 0..<w {
                let i = (y * w + x) * 4
                let d = abs(Int(pixels[i]) - bgR)
                    + abs(Int(pixels[i + 1]) - bgG)
                    + abs(Int(pixels[i + 2]) - bgB)
                if d > threshold {
                    mask[y * w + x] = true
                }
            }
        }

        var visited = [Bool](repeating: false, count: w * h)
        var queueX: [Int] = []
        var queueY: [Int] = []
        var found: [CGRect] = []
        let minCompPixels = max(60, (w * h) / 60)

        for sy in topSkip..<h {
            for sx in 0..<w {
                let startIdx = sy * w + sx
                if !mask[startIdx] || visited[startIdx] { continue }

                visited[startIdx] = true
                queueX.removeAll(keepingCapacity: true)
                queueY.removeAll(keepingCapacity: true)
                queueX.append(sx)
                queueY.append(sy)

                var head = 0
                var minX = sx, maxX = sx
                var minY = sy, maxY = sy
                var count = 0

                while head < queueX.count {
                    let cx = queueX[head]
                    let cy = queueY[head]
                    head += 1
                    count += 1

                    if cx < minX { minX = cx }
                    if cx > maxX { maxX = cx }
                    if cy < minY { minY = cy }
                    if cy > maxY { maxY = cy }

                    let neighbors = [(cx - 1, cy), (cx + 1, cy), (cx, cy - 1), (cx, cy + 1)]
                    for (nx, ny) in neighbors {
                        guard nx >= 0, nx < w, ny >= topSkip, ny < h else { continue }
                        let nIdx = ny * w + nx
                        if mask[nIdx] && !visited[nIdx] {
                            visited[nIdx] = true
                            queueX.append(nx)
                            queueY.append(ny)
                        }
                    }
                }

                guard count >= minCompPixels else { continue }
                let bw = maxX - minX + 1
                let bh = maxY - minY + 1
                guard bw >= 16, bh >= 12 else { continue }

                let touchesLeft = minX <= 1
                let touchesRight = maxX >= w - 2
                let touchesBottom = maxY >= h - 2
                let touchesTop = minY <= topSkip + 1
                let edgeTouches = (touchesLeft ? 1 : 0) + (touchesRight ? 1 : 0) + (touchesBottom ? 1 : 0) + (touchesTop ? 1 : 0)
                if edgeTouches >= 3 { continue }

                let fillRatio = Double(count) / Double(bw * bh)
                guard fillRatio >= 0.52 else { continue }

                let pxMinX = CGFloat(minX) / downScale
                let pxMinY = CGFloat(minY) / downScale
                let pxW = CGFloat(bw) / downScale
                let pxH = CGFloat(bh) / downScale

                let globalRect = CGRect(
                    x: windowFrame.minX + pxMinX * scaleX,
                    y: windowFrame.minY + pxMinY * scaleY,
                    width: pxW * scaleX,
                    height: pxH * scaleY
                )
                found.append(globalRect)
            }
        }

        return found
    }
}
