import CoreGraphics
import Foundation

struct PetPositionStore {
    let defaults: UserDefaults
    private let key = "BAT.petOrigin"

    func save(_ origin: CGPoint) {
        defaults.set([Double(origin.x), Double(origin.y)], forKey: key)
    }

    func restoredOrigin(in frames: [CGRect], windowSize: CGSize) -> CGPoint? {
        guard let primary = frames.first else { return nil }
        let fallback = PetPlacement.bottomTrailingOrigin(in: primary, windowSize: windowSize)
        guard let values = defaults.array(forKey: key) as? [Double],
              values.count == 2, values.allSatisfy({ $0.isFinite }) else {
            return PetPlacement.clampedOrigin(fallback, windowSize: windowSize, in: primary)
        }
        let origin = CGPoint(x: values[0], y: values[1])
        let panel = CGRect(origin: origin, size: windowSize)
        func overlap(_ frame: CGRect) -> CGFloat {
            let rect = frame.intersection(panel)
            return rect.isEmpty ? 0 : rect.width * rect.height
        }
        let best = frames.max { overlap($0) < overlap($1) } ?? primary
        return PetPlacement.clampedOrigin(origin, windowSize: windowSize, in: best)
    }
}

enum PetPlacement {
    static let defaultMargin: CGFloat = 24

    static func bottomTrailingOrigin(
        in visibleFrame: CGRect,
        windowSize: CGSize,
        margin: CGFloat = defaultMargin
    ) -> CGPoint {
        CGPoint(
            x: visibleFrame.maxX - windowSize.width - margin,
            y: visibleFrame.minY + margin
        )
    }

    static func clampedOrigin(
        _ origin: CGPoint,
        windowSize: CGSize,
        in visibleFrame: CGRect
    ) -> CGPoint {
        let maximumX = max(visibleFrame.minX, visibleFrame.maxX - windowSize.width)
        let maximumY = max(visibleFrame.minY, visibleFrame.maxY - windowSize.height)

        return CGPoint(
            x: min(max(origin.x, visibleFrame.minX), maximumX),
            y: min(max(origin.y, visibleFrame.minY), maximumY)
        )
    }
}

enum ChatBubbleEdge: CaseIterable, Equatable {
    case above
    case below
    case left
    case right
}

struct ChatBubblePosition: Equatable {
    let origin: CGPoint
    let edge: ChatBubbleEdge
}

enum ChatBubblePlacement {
    static let gap: CGFloat = 10

    static func position(
        anchorFrame: CGRect,
        bubbleSize: CGSize,
        in visibleFrame: CGRect,
        gap: CGFloat = gap
    ) -> ChatBubblePosition {
        let candidateEdges: [ChatBubbleEdge] = [.above, .below, .left, .right]

        for edge in candidateEdges {
            guard hasSpace(
                for: edge,
                anchorFrame: anchorFrame,
                bubbleSize: bubbleSize,
                visibleFrame: visibleFrame,
                gap: gap
            ) else { continue }

            let origin = proposedOrigin(
                for: edge,
                anchorFrame: anchorFrame,
                bubbleSize: bubbleSize,
                gap: gap
            )
            return ChatBubblePosition(
                origin: PetPlacement.clampedOrigin(
                    origin,
                    windowSize: bubbleSize,
                    in: visibleFrame
                ),
                edge: edge
            )
        }

        let bestEdge = candidateEdges.max { first, second in
            visibleArea(
                for: first,
                anchorFrame: anchorFrame,
                bubbleSize: bubbleSize,
                visibleFrame: visibleFrame,
                gap: gap
            ) < visibleArea(
                for: second,
                anchorFrame: anchorFrame,
                bubbleSize: bubbleSize,
                visibleFrame: visibleFrame,
                gap: gap
            )
        } ?? .above

        let proposed = proposedOrigin(
            for: bestEdge,
            anchorFrame: anchorFrame,
            bubbleSize: bubbleSize,
            gap: gap
        )
        return ChatBubblePosition(
            origin: PetPlacement.clampedOrigin(
                proposed,
                windowSize: bubbleSize,
                in: visibleFrame
            ),
            edge: bestEdge
        )
    }

    private static func hasSpace(
        for edge: ChatBubbleEdge,
        anchorFrame: CGRect,
        bubbleSize: CGSize,
        visibleFrame: CGRect,
        gap: CGFloat
    ) -> Bool {
        switch edge {
        case .above:
            bubbleSize.width <= visibleFrame.width
                && anchorFrame.maxY + gap + bubbleSize.height <= visibleFrame.maxY
        case .below:
            bubbleSize.width <= visibleFrame.width
                && anchorFrame.minY - gap - bubbleSize.height >= visibleFrame.minY
        case .left:
            bubbleSize.height <= visibleFrame.height
                && anchorFrame.minX - gap - bubbleSize.width >= visibleFrame.minX
        case .right:
            bubbleSize.height <= visibleFrame.height
                && anchorFrame.maxX + gap + bubbleSize.width <= visibleFrame.maxX
        }
    }

    private static func proposedOrigin(
        for edge: ChatBubbleEdge,
        anchorFrame: CGRect,
        bubbleSize: CGSize,
        gap: CGFloat
    ) -> CGPoint {
        switch edge {
        case .above:
            CGPoint(
                x: anchorFrame.midX - (bubbleSize.width / 2),
                y: anchorFrame.maxY + gap
            )
        case .below:
            CGPoint(
                x: anchorFrame.midX - (bubbleSize.width / 2),
                y: anchorFrame.minY - bubbleSize.height - gap
            )
        case .left:
            CGPoint(
                x: anchorFrame.minX - bubbleSize.width - gap,
                y: anchorFrame.midY - (bubbleSize.height / 2)
            )
        case .right:
            CGPoint(
                x: anchorFrame.maxX + gap,
                y: anchorFrame.midY - (bubbleSize.height / 2)
            )
        }
    }

    private static func visibleArea(
        for edge: ChatBubbleEdge,
        anchorFrame: CGRect,
        bubbleSize: CGSize,
        visibleFrame: CGRect,
        gap: CGFloat
    ) -> CGFloat {
        let frame = CGRect(
            origin: proposedOrigin(
                for: edge,
                anchorFrame: anchorFrame,
                bubbleSize: bubbleSize,
                gap: gap
            ),
            size: bubbleSize
        )
        let intersection = frame.intersection(visibleFrame)
        return intersection.isNull ? 0 : intersection.width * intersection.height
    }
}
