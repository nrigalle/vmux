import SwiftUI

/// The pin of the approved design: a small outlined pin, upright. Drawn from the design's own
/// path (a 12 by 12 box), since the system's pin is larger and heavier at this size.
struct HubPinShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        // The head, widening to its base.
        path.move(to: CGPoint(x: 4.2, y: 1.5))
        path.addLine(to: CGPoint(x: 7.8, y: 1.5))
        path.addLine(to: CGPoint(x: 7.3, y: 4.5))
        path.addLine(to: CGPoint(x: 9, y: 6.4))
        path.addLine(to: CGPoint(x: 9, y: 7))
        path.addLine(to: CGPoint(x: 3, y: 7))
        path.addLine(to: CGPoint(x: 3, y: 6.4))
        path.addLine(to: CGPoint(x: 4.7, y: 4.5))
        path.closeSubpath()
        // The needle.
        path.move(to: CGPoint(x: 6, y: 7))
        path.addLine(to: CGPoint(x: 6, y: 10.5))
        return path.applying(CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: rect.width / 12, y: rect.height / 12))
    }
}

/// The two people that stand for the whole team in the chat list, from the design's own paths
/// (a 20 by 14 box): one in front, one smaller behind its shoulder.
struct HubPeopleShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addEllipse(in: CGRect(x: 7 - 2.6, y: 4 - 2.6, width: 5.2, height: 5.2))
        path.move(to: CGPoint(x: 1.5, y: 13))
        path.addCurve(to: CGPoint(x: 7, y: 8.4), control1: CGPoint(x: 1.9, y: 10), control2: CGPoint(x: 4.1, y: 8.4))
        path.addCurve(to: CGPoint(x: 12.5, y: 13), control1: CGPoint(x: 9.9, y: 8.4), control2: CGPoint(x: 12.1, y: 10))
        path.addEllipse(in: CGRect(x: 14.5 - 2, y: 4.6 - 2, width: 4, height: 4))
        path.move(to: CGPoint(x: 14.8, y: 8.6))
        path.addCurve(to: CGPoint(x: 18.5, y: 12.6), control1: CGPoint(x: 16.8, y: 8.8), control2: CGPoint(x: 18.2, y: 10.2))
        return path.applying(CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: rect.width / 20, y: rect.height / 14))
    }
}
