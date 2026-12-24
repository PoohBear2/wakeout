import SwiftUI

/// A little stick figure that shows how each exercise goes — the app's one
/// illustration style. It morphs between the start of the move and its far
/// end, so the same drawing serves as:
///
///   • the looping demo on catalog cards and the exercise page;
///   • the setup card on the challenge screen ("this is what to do");
///   • the corner guide while counting, always showing the NEXT position
///     and flashing green when you hit it.
///
/// Every pose is a handful of points in a unit box, so it scales to any
/// size and animates for free.
struct ExerciseFigure: View {
    let exercise: Exercise
    /// nil = loop the move forever; otherwise 0 (start) … 1 (far end).
    var progress: CGFloat? = nil
    var color: Color = .white
    var lineWidth: CGFloat = 4
    var dashed = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if exercise.isGame {
                GameFigure(exercise: exercise, animated: progress == nil)
            } else if let progress {
                figure(progress, mirrored: false)
                    .animation(.spring(response: 0.35, dampingFraction: 0.75), value: progress)
            } else if reduceMotion {
                figure(1, mirrored: false)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { tl in
                    let period = ExerciseFigureShape.period(exercise)
                    let t = tl.date.timeIntervalSinceReferenceDate / period
                    let phase = t - t.rounded(.down)
                    // Ease out and back, with a short rest at each end.
                    let p = 0.5 - 0.5 * cos(2 * .pi * phase)
                    let eased = min(1, max(0, (p - 0.08) / 0.84))
                    // High knees alternate legs: mirror every other cycle.
                    let mirrored = exercise == .highKnees && Int(t.rounded(.down)) % 2 == 1
                    figure(CGFloat(eased), mirrored: mirrored)
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private func figure(_ p: CGFloat, mirrored: Bool) -> some View {
        ExerciseFigureShape(exercise: exercise, progress: p)
            .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round,
                                              dash: dashed ? [lineWidth * 1.6, lineWidth * 2] : []))
            .scaleEffect(x: mirrored ? -1 : 1, y: 1)
    }
}

struct ExerciseFigureShape: Shape {
    let exercise: Exercise
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    /// Seconds for one full out-and-back of the looping demo.
    static func period(_ exercise: Exercise) -> Double {
        switch exercise {
        case .jumpingJack: return 1.0
        case .highKnees:   return 0.7
        case .plank:       return 4.0
        case .burpee:      return 2.6
        default:           return 2.2
        }
    }

    /// One pose: 13 points in a unit box (x right, y DOWN).
    struct Pose {
        var head: CGPoint
        var shoulderL: CGPoint, shoulderR: CGPoint
        var elbowL: CGPoint, elbowR: CGPoint
        var handL: CGPoint, handR: CGPoint
        var hipL: CGPoint, hipR: CGPoint
        var kneeL: CGPoint, kneeR: CGPoint
        var footL: CGPoint, footR: CGPoint

        var all: [CGPoint] {
            [head, shoulderL, shoulderR, elbowL, elbowR, handL, handR, hipL, hipR, kneeL, kneeR, footL, footR]
        }

        init(_ v: [CGFloat]) {
            func p(_ i: Int) -> CGPoint { CGPoint(x: v[i * 2], y: v[i * 2 + 1]) }
            head = p(0); shoulderL = p(1); shoulderR = p(2); elbowL = p(3); elbowR = p(4)
            handL = p(5); handR = p(6); hipL = p(7); hipR = p(8); kneeL = p(9); kneeR = p(10)
            footL = p(11); footR = p(12)
        }

        /// A side-on body is one line: both arms and both legs coincide
        /// unless given separately.
        static func side(head: (CGFloat, CGFloat), shoulder: (CGFloat, CGFloat),
                         elbow: (CGFloat, CGFloat), hand: (CGFloat, CGFloat),
                         hip: (CGFloat, CGFloat),
                         kneeA: (CGFloat, CGFloat), footA: (CGFloat, CGFloat),
                         kneeB: (CGFloat, CGFloat)? = nil, footB: (CGFloat, CGFloat)? = nil) -> Pose {
            let kb = kneeB ?? kneeA, fb = footB ?? footA
            return Pose([head.0, head.1, shoulder.0, shoulder.1, shoulder.0, shoulder.1,
                         elbow.0, elbow.1, elbow.0, elbow.1, hand.0, hand.1, hand.0, hand.1,
                         hip.0, hip.1, hip.0, hip.1, kneeA.0, kneeA.1, kb.0, kb.1,
                         footA.0, footA.1, fb.0, fb.1])
        }
    }

    // Front-on standing, arms by the sides.
    private static let stand = Pose([0.50, 0.11, 0.40, 0.26, 0.60, 0.26, 0.36, 0.42, 0.64, 0.42,
                                     0.35, 0.57, 0.65, 0.57, 0.44, 0.55, 0.56, 0.55,
                                     0.44, 0.74, 0.56, 0.74, 0.44, 0.93, 0.56, 0.93])
    // Side-on standing (a line).
    private static let standSide = Pose.side(head: (0.50, 0.11), shoulder: (0.50, 0.26), elbow: (0.50, 0.42),
                                             hand: (0.51, 0.57), hip: (0.50, 0.55),
                                             kneeA: (0.50, 0.74), footA: (0.50, 0.93))
    private static let pushupTop = Pose.side(head: (0.83, 0.48), shoulder: (0.72, 0.57), elbow: (0.72, 0.74),
                                             hand: (0.72, 0.90), hip: (0.42, 0.68),
                                             kneeA: (0.26, 0.78), footA: (0.10, 0.88))

    static func poses(_ exercise: Exercise) -> (rest: Pose, peak: Pose) {
        switch exercise {
        case .pushup:
            return (pushupTop,
                    .side(head: (0.84, 0.74), shoulder: (0.72, 0.80), elbow: (0.60, 0.72),
                          hand: (0.72, 0.90), hip: (0.42, 0.82), kneeA: (0.26, 0.86), footA: (0.10, 0.90)))
        case .squat:
            var rest = stand
            rest.footL.x = 0.40; rest.footR.x = 0.60; rest.kneeL.x = 0.41; rest.kneeR.x = 0.59
            return (rest,
                    Pose([0.50, 0.33, 0.40, 0.47, 0.60, 0.47, 0.37, 0.55, 0.63, 0.55,
                          0.44, 0.50, 0.56, 0.50, 0.44, 0.71, 0.56, 0.71,
                          0.31, 0.74, 0.69, 0.74, 0.38, 0.93, 0.62, 0.93]))
        case .jumpingJack:
            return (stand,
                    Pose([0.50, 0.12, 0.40, 0.27, 0.60, 0.27, 0.33, 0.14, 0.67, 0.14,
                          0.30, 0.01, 0.70, 0.01, 0.44, 0.56, 0.56, 0.56,
                          0.36, 0.75, 0.64, 0.75, 0.27, 0.93, 0.73, 0.93]))
        case .highKnees:
            return (stand,
                    Pose([0.50, 0.11, 0.40, 0.26, 0.60, 0.26, 0.34, 0.40, 0.67, 0.40,
                          0.40, 0.30, 0.62, 0.52, 0.44, 0.55, 0.56, 0.55,
                          0.41, 0.52, 0.56, 0.74, 0.43, 0.72, 0.56, 0.93]))
        case .lunge:
            return (standSide,
                    .side(head: (0.50, 0.25), shoulder: (0.50, 0.39), elbow: (0.48, 0.54),
                          hand: (0.53, 0.64), hip: (0.50, 0.68),
                          kneeA: (0.67, 0.72), footA: (0.67, 0.93),
                          kneeB: (0.38, 0.88), footB: (0.21, 0.89)))
        case .burpee:
            return (standSide, pushupTop)
        case .situp:
            return (.side(head: (0.12, 0.81), shoulder: (0.22, 0.84), elbow: (0.25, 0.75),
                          hand: (0.16, 0.76), hip: (0.50, 0.86), kneeA: (0.68, 0.62), footA: (0.84, 0.87)),
                    .side(head: (0.49, 0.43), shoulder: (0.46, 0.56), elbow: (0.55, 0.62),
                          hand: (0.62, 0.56), hip: (0.50, 0.86), kneeA: (0.68, 0.62), footA: (0.84, 0.87)))
        case .plank:
            return (.side(head: (0.84, 0.80), shoulder: (0.72, 0.84), elbow: (0.72, 0.89),
                          hand: (0.86, 0.89), hip: (0.42, 0.86), kneeA: (0.26, 0.87), footA: (0.10, 0.88)),
                    .side(head: (0.83, 0.57), shoulder: (0.72, 0.66), elbow: (0.72, 0.89),
                          hand: (0.86, 0.89), hip: (0.42, 0.74), kneeA: (0.26, 0.81), footA: (0.10, 0.88)))
        case .flight, .dance, .hunt:
            return (stand, stand)   // drawn by `GameFigure`, not as a stick figure
        }
    }

    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let box = CGRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side)
        let (a, b) = Self.poses(exercise)
        let pts = zip(a.all, b.all).map { p, q in
            CGPoint(x: box.minX + (p.x + (q.x - p.x) * progress) * side,
                    y: box.minY + (p.y + (q.y - p.y) * progress) * side)
        }
        let head = pts[0], sL = pts[1], sR = pts[2], eL = pts[3], eR = pts[4], hL = pts[5], hR = pts[6]
        let hipL = pts[7], hipR = pts[8], kL = pts[9], kR = pts[10], fL = pts[11], fR = pts[12]
        let sMid = CGPoint(x: (sL.x + sR.x) / 2, y: (sL.y + sR.y) / 2)
        let hipMid = CGPoint(x: (hipL.x + hipR.x) / 2, y: (hipL.y + hipR.y) / 2)

        var path = Path()
        let r = 0.075 * side
        path.addEllipse(in: CGRect(x: head.x - r, y: head.y - r, width: r * 2, height: r * 2))
        func line(_ points: CGPoint...) {
            path.move(to: points[0])
            points.dropFirst().forEach { path.addLine(to: $0) }
        }
        line(sL, sR)
        line(sMid, hipMid)
        line(hipL, hipR)
        line(sL, eL, hL)
        line(sR, eR, hR)
        line(hipL, kL, fL)
        line(hipR, kR, fR)
        // The floor.
        let floorY = box.minY + 0.965 * side
        path.move(to: CGPoint(x: box.minX + 0.04 * side, y: floorY))
        path.addLine(to: CGPoint(x: box.minX + 0.96 * side, y: floorY))
        return path
    }
}

/// The figure on a soft round badge in the exercise's colour — catalog
/// cards, pickers, the coach.
struct ExerciseBadge: View {
    let exercise: Exercise
    var size: CGFloat = 64
    var animated = true

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.32, style: .continuous)
        ExerciseFigure(exercise: exercise, progress: animated ? nil : 0.55,
                       color: .white, lineWidth: max(2, size * 0.045))
            // A game's little scene runs to the edges.
            .padding(exercise.isGame ? 0 : size * 0.14)
            .frame(width: size, height: size)
            .background(exercise.gradient)
            .clipShape(shape)
            .shadow(color: exercise.tint.opacity(0.35), radius: size * 0.14, y: size * 0.06)
    }
}

extension Exercise {
    /// Each exercise has its own candy colour, so a glance tells them apart.
    var tint: Color {
        switch self {
        case .pushup:      return Color(red: 0.55, green: 0.45, blue: 0.97)
        case .squat:       return Color(red: 0.98, green: 0.55, blue: 0.30)
        case .jumpingJack: return Color(red: 0.99, green: 0.74, blue: 0.20)
        case .plank:       return Color(red: 0.20, green: 0.72, blue: 0.62)
        case .situp:       return Color(red: 0.96, green: 0.38, blue: 0.48)
        case .lunge:       return Color(red: 0.30, green: 0.62, blue: 0.98)
        case .highKnees:   return Color(red: 0.94, green: 0.42, blue: 0.80)
        case .burpee:      return Color(red: 0.40, green: 0.78, blue: 0.32)
        case .flight:      return Color(red: 0.32, green: 0.66, blue: 0.95)
        case .dance:       return Color(red: 0.36, green: 0.22, blue: 0.66)
        case .hunt:        return Color(red: 0.90, green: 0.27, blue: 0.42)
        }
    }

    var gradient: LinearGradient {
        LinearGradient(colors: [tint.opacity(0.78), tint],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

#Preview {
    ScrollView {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 110))], spacing: 16) {
            ForEach(Exercise.allCases) { e in
                VStack {
                    ExerciseBadge(exercise: e, size: 96)
                    Text(e.title).font(.caption.weight(.bold))
                }
            }
        }
        .padding()
    }
}
