import SceneKit
import SwiftUI

/// CleanMac's own 3D worlds. Surfaces are generated here, so no image files are needed.
enum GlobeStyle: CaseIterable {
    case tide, dune, ember

    var glow: Color {
        switch self {
        case .tide: return Color(red: 0.42, green: 0.62, blue: 0.95)
        case .dune: return Color(red: 0.93, green: 0.64, blue: 0.32)
        case .ember: return Color(red: 0.98, green: 0.52, blue: 0.16)
        }
    }

    /// Colour stops from low to high ground.
    fileprivate var stops: [(Float, SIMD3<Float>)] {
        switch self {
        case .tide:
            return [(0, [10, 28, 70]), (0.50, [28, 84, 150]), (0.54, [196, 180, 128]),
                    (0.60, [66, 132, 82]), (0.72, [52, 96, 66]), (1, [232, 238, 244])]
        case .dune:
            return [(0, [92, 52, 34]), (0.35, [168, 104, 60]), (0.50, [232, 200, 152]),
                    (0.65, [184, 122, 76]), (1, [244, 224, 188])]
        case .ember:
            return [(0, [120, 26, 6]), (0.45, [214, 72, 8]), (0.60, [250, 140, 20]),
                    (1, [255, 226, 130])]
        }
    }
}

private enum GlobeTexture {
    static var cache: [GlobeStyle: CGImage] = [:]

    private static func hash(_ x: Int32, _ y: Int32, _ z: Int32) -> Float {
        var h = UInt32(bitPattern: x &* 374_761_393 &+ y &* 668_265_263 &+ z &* 1_440_662_683)
        h = (h ^ (h >> 13)) &* 1_274_126_177
        return Float((h ^ (h >> 16)) & 0xFFFF) / 65535
    }

    private static func noise(_ p: SIMD3<Float>) -> Float {
        let f = p.rounded(.down)
        let x = Int32(f.x), y = Int32(f.y), z = Int32(f.z)
        var t = p - f
        t = t * t * (3 - 2 * t)
        func mix(_ a: Float, _ b: Float, _ k: Float) -> Float { a + (b - a) * k }
        func row(_ dy: Int32, _ dz: Int32) -> Float {
            mix(hash(x, y + dy, z + dz), hash(x + 1, y + dy, z + dz), t.x)
        }
        return mix(mix(row(0, 0), row(1, 0), t.y), mix(row(0, 1), row(1, 1), t.y), t.z)
    }

    private static func fbm(_ p: SIMD3<Float>) -> Float {
        var sum: Float = 0, amp: Float = 0.5, q = p
        for _ in 0..<5 {
            sum += amp * noise(q)
            q *= 2.07
            amp *= 0.5
        }
        return sum / 0.97
    }

    /// Broken white cloud cover, clear where the noise is low.
    static func clouds() -> CGImage? {
        render(width: 1024, height: 512, alpha: true) { p in
            let v = fbm(p * 3.1 + fbm(p * 6) * 1.2 + 41)
            let a = min(max((v - 0.50) * 4, 0), 1) * 0.85
            return SIMD4<Float>(255 * a, 255 * a, 255 * a, 255 * a) // premultiplied
        }
    }

    private static func render(width w: Int, height h: Int, alpha: Bool,
                               color: (SIMD3<Float>) -> SIMD4<Float>) -> CGImage? {
        var pixels = [UInt8](repeating: 255, count: w * h * 4)
        for row in 0..<h {
            let lat = (Float(row) / Float(h - 1) - 0.5) * .pi
            for col in 0..<w {
                let lon = Float(col) / Float(w) * 2 * .pi
                let c = color(SIMD3<Float>(cos(lat) * cos(lon), sin(lat), cos(lat) * sin(lon)))
                let i = (row * w + col) * 4
                pixels[i] = UInt8(c.x)
                pixels[i + 1] = UInt8(c.y)
                pixels[i + 2] = UInt8(c.z)
                pixels[i + 3] = UInt8(c.w)
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        let info: CGImageAlphaInfo = alpha ? .premultipliedLast : .noneSkipLast
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: info.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// Equirectangular map sampled on the sphere itself, so there is no seam.
    static func image(_ style: GlobeStyle) -> CGImage? {
        if let hit = cache[style] { return hit }
        let w = 1024, h = 512
        let image = render(width: w, height: h, alpha: false) { p in
                var v: Float
                switch style {
                case .tide: v = fbm(p * 2.4 + 11)
                case .dune: v = fbm(SIMD3(p.x, p.y * 7, p.z) + fbm(p * 3) * 1.6)  // bands
                case .ember: v = fbm(p * 6 + fbm(p * 4) * 2)
                }
                v = min(max((v - 0.5) * 1.6 + 0.5, 0), 1) // more contrast
                let stops = style.stops
                let hi = stops.firstIndex { $0.0 >= v } ?? stops.count - 1
                let lo = max(hi - 1, 0)
                let span = max(stops[hi].0 - stops[lo].0, 0.0001)
                let c = stops[lo].1 + (stops[hi].1 - stops[lo].1) * min(max((v - stops[lo].0) / span, 0), 1)
                return SIMD4<Float>(c, 255)
        }
        cache[style] = image
        return image
    }
}

/// One kind of clutter circling the globe; `share` is its part of the total, 0 to 1.
struct Moon: Hashable {
    let color: Color
    let share: Double
}

private struct GlobeScene: NSViewRepresentable {
    let style: GlobeStyle
    let turn: TimeInterval?
    var moons: [Moon] = []
    var still = false

    func makeNSView(context: Context) -> SCNView {
        let scene = SCNScene()
        let sphere = SCNSphere(radius: 1)
        sphere.segmentCount = 96
        let material = sphere.firstMaterial!
        material.diffuse.contents = GlobeTexture.image(style)
        material.lightingModel = style == .ember ? .constant : .blinn
        material.diffuse.mipFilter = .linear
        material.specular.contents = NSColor(white: style == .tide ? 0.45 : 0.12, alpha: 1)
        material.shininess = 0.25
        let globe = SCNNode(geometry: sphere)
        if style == .tide {
            let shell = SCNSphere(radius: 1.018)
            shell.segmentCount = 96
            shell.firstMaterial?.diffuse.contents = GlobeTexture.clouds()
            shell.firstMaterial?.writesToDepthBuffer = false
            let cover = SCNNode(geometry: shell)
            if !still {
                cover.runAction(.repeatForever(.rotateBy(x: 0, y: .pi * 2, z: 0, duration: 90)))
            }
            globe.addChildNode(cover) // drifts over the ground as the world turns
        }
        scene.rootNode.addChildNode(atmosphere())
        let tilt = SCNNode()
        tilt.name = "tilt"
        tilt.eulerAngles.z = -0.3
        tilt.addChildNode(globe)
        scene.rootNode.addChildNode(tilt)

        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = 30
        // Vertical field of view: orbits need the camera further back.
        camera.position = moons.isEmpty ? SCNVector3(0, 0, 4.5) : SCNVector3(0, 0, 7.4)
        scene.rootNode.addChildNode(camera)
        let sun = SCNNode()
        sun.light = SCNLight()
        sun.light?.type = .directional
        sun.light?.intensity = 1100
        sun.eulerAngles = SCNVector3(-0.5, -0.7, 0)
        scene.rootNode.addChildNode(sun)
        let fill = SCNNode()
        fill.light = SCNLight()
        fill.light?.type = .ambient
        fill.light?.intensity = 140
        scene.rootNode.addChildNode(fill)

        for (index, moon) in moons.enumerated() {
            let radius = 1.45 + CGFloat(index) * 0.27
            let plane = SCNNode() // tipped toward the viewer
            plane.eulerAngles = SCNVector3(0.42, 0, -0.16)
            let ring = SCNTorus(ringRadius: radius, pipeRadius: 0.005)
            ring.ringSegmentCount = 160
            ring.firstMaterial?.lightingModel = .constant
            ring.firstMaterial?.diffuse.contents = NSColor(moon.color).withAlphaComponent(0.45)
            plane.addChildNode(SCNNode(geometry: ring))

            // Volume, not radius, follows the share, with a floor so small ones stay visible.
            let ball = SCNSphere(radius: 0.07 + 0.2 * CGFloat(cbrt(moon.share)))
            ball.segmentCount = 48
            ball.firstMaterial?.diffuse.contents = GlobeTexture.image(.dune)
            ball.firstMaterial?.multiply.contents = NSColor(moon.color)
            ball.firstMaterial?.emission.contents = NSColor(moon.color).withAlphaComponent(0.30)
            let body = SCNNode(geometry: ball)
            body.position = SCNVector3(radius, 0, 0)
            let pivot = SCNNode()
            pivot.eulerAngles.y = CGFloat(index) * 2.4 // spread the starting places
            pivot.addChildNode(body)
            if !still {
                pivot.runAction(.repeatForever(.rotateBy(x: 0, y: .pi * 2, z: 0, duration: 18 + Double(index) * 9)))
            }
            plane.addChildNode(pivot)
            scene.rootNode.addChildNode(plane)
        }

        // Coloured light from behind picks out the night edge.
        let rim = SCNNode()
        rim.light = SCNLight()
        rim.light?.type = .directional
        rim.light?.color = NSColor(style.glow)
        rim.light?.intensity = 700
        rim.eulerAngles = SCNVector3(0.3, 2.5, 0)
        scene.rootNode.addChildNode(rim)

        let view = SCNView()
        view.scene = scene
        view.backgroundColor = .clear
        view.antialiasingMode = .multisampling4X
        spin(view)
        return view
    }

    func updateNSView(_ view: SCNView, context: Context) { spin(view) }

    /// A shell that is clear face-on and glows toward the edge, like air around a planet.
    private func atmosphere() -> SCNNode {
        let shell = SCNSphere(radius: 1.07)
        shell.segmentCount = 96
        let m = shell.firstMaterial!
        m.lightingModel = .constant
        m.diffuse.contents = NSColor(style.glow)
        m.blendMode = .add
        m.writesToDepthBuffer = false
        m.shaderModifiers = [.fragment: """
        #pragma transparent
        #pragma body
        float facing = saturate(dot(normalize(_surface.view), normalize(_surface.normal)));
        float edge = pow(1.0 - facing, 2.2) * smoothstep(0.0, 0.35, facing);
        _output.color = float4(_surface.diffuse.rgb * edge * 1.6, edge * 0.8);
        """]
        let node = SCNNode(geometry: shell)
        node.name = "air"
        return node
    }

    private func spin(_ view: SCNView) {
        let globe = view.scene?.rootNode.childNode(withName: "tilt", recursively: false)?.childNodes.first
        let key = turn.map { "spin\($0)" }
        guard globe?.actionKeys.first != key else { return }
        globe?.removeAllActions()
        if let turn, let key {
            globe?.runAction(.repeatForever(.rotateBy(x: 0, y: .pi * 2, z: 0, duration: turn)), forKey: key)
        }
    }
}

struct GlobeView: View {
    let style: GlobeStyle
    var size: CGFloat = 220
    var fast = false
    var moons: [Moon] = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let globe = moons.isEmpty ? size : size * 0.62
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [style.glow.opacity(0.4), .clear], center: .center,
                                     startRadius: globe * 0.36, endRadius: globe * 0.68))
                .frame(width: globe * 1.36, height: globe * 1.36)
            // The lone sphere fills about 83% of the scene, so pad the view to match `size`.
            GlobeScene(style: style, turn: reduceMotion ? nil : (fast ? 6 : 40), moons: moons, still: reduceMotion)
                .id(moons) // the scene is built once, so new data needs a new one
                .frame(width: moons.isEmpty ? size * 1.2 : size * 2.1, height: moons.isEmpty ? size * 1.2 : size * 1.07)
        }
        .frame(height: size * 1.1)
        .accessibilityHidden(true) // the legend below says the same in words
    }
}

/// Faint fixed stars behind the dark theme.
struct Starfield: View {
    var body: some View {
        Canvas { context, size in
            var seed: UInt64 = 7
            func next() -> Double {
                seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return Double(seed >> 33) / Double(1 << 31)
            }
            for _ in 0..<140 {
                let spot = CGRect(x: next() * size.width, y: next() * size.height,
                                  width: 0.8 + next() * 1.4, height: 0.8 + next() * 1.4)
                context.fill(Path(ellipseIn: spot), with: .color(.white.opacity(0.08 + next() * 0.30)))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
