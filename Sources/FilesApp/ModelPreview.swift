// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import AppKit
import FilesCore
import ModelIO
import SceneKit
import SceneKit.ModelIO
import SwiftUI

/// A 3D model in the preview panel, with a camera you can orbit, zoom and pan.
struct ModelPreview: View {
    let item: FileItem
    @State private var phase = Phase.waiting
    @State private var resets = 0
    private enum Phase { case waiting, asking(String), loading, shown(Loaded), failed(String) }

    /// Bigger files, and files that are only in the cloud, load when you ask, not on selection.
    static let askAbove: Int64 = 400_000_000

    var body: some View {
        ZStack {
            switch phase {
            case .waiting, .loading: ProgressView().controlSize(.small)
            case .asking(let why):
                VStack(spacing: 8) {
                    Image(systemName: "cube.transparent").font(.system(size: 34, weight: .light)).foregroundStyle(.secondary).accessibilityHidden(true)
                    Text(why).font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button("Show Model") { Task { await load() } }
                }.padding()
            case .failed(let why):
                VStack(spacing: 8) {
                    Image(systemName: "cube.transparent").font(.system(size: 34, weight: .light)).foregroundStyle(.secondary).accessibilityHidden(true)
                    Text(why).font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }.padding()
            case .shown(let m):
                ModelView(loaded: m, resets: resets).accessibilityLabel("3D preview of \(item.name)")
                    .overlay(alignment: .topTrailing) {
                        Button { resets += 1 } label: { Image(systemName: "scope").frame(width: 22, height: 22).contentShape(Rectangle()) }
                            .buttonStyle(.plain).foregroundStyle(.secondary).help("Reset the view (or double-click the model)").accessibilityLabel("Reset view").padding(6)
                    }
                    .overlay(alignment: .bottom) {
                        HStack {
                            Text("\(m.triangles.formatted()) triangles")
                            Spacer(minLength: 8)
                            Text("Drag to orbit · ⌥-drag to pan · scroll to zoom").lineLimit(1).truncationMode(.head)
                        }
                        .font(.system(size: 10)).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.vertical, 5)
                    }
                    .environment(\.colorScheme, .dark) // the backdrop is dark in light mode too
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { if case .shown = phase { ViewerScene.backdrop } else { Color.primary.opacity(0.05) } }
        .clipShape(.rect(cornerRadius: 9))
        .task(id: item.path) { await start() }
    }

    private func start() async {
        var s = stat()
        let dataless = stat(item.path, &s) == 0 && s.st_flags & UInt32(SF_DATALESS) != 0
        if dataless { phase = .asking("This model is in the cloud. Showing it downloads it."); return }
        if let size = item.size, size > Self.askAbove { phase = .asking("This model is \(Format.size(size)), so it may take a while to show."); return }
        await load()
    }

    private func load() async {
        phase = .loading
        let url = URL(fileURLWithPath: item.path)
        let result = await Task.detached(priority: .userInitiated) { () -> Result<Loaded, Error> in
            Result { try ModelLoader.load(url) }
        }.value
        guard !Task.isCancelled else { return }
        switch result {
        case .success(let m): phase = .shown(m)
        case .failure(let e): phase = .failed((e as? LocalizedError)?.errorDescription ?? "This model couldn't be shown.")
        }
    }
}

/// A scene ready to show. SceneKit scenes aren't Sendable, but this one is handed over once and then only used on the main thread.
final class Loaded: @unchecked Sendable {
    let scene: SCNScene, model: SCNNode, triangles: Int
    /// Whether the model brings animations of its own. Only then does the view draw every frame.
    let animated: Bool
    init(scene: SCNScene, model: SCNNode, triangles: Int, animated: Bool) { self.scene = scene; self.model = model; self.triangles = triangles; self.animated = animated }
}

enum ModelLoader {
    /// SceneKit reads these itself (USD through Model I/O).
    private static let sceneKit: Set<String> = ["usdz", "usd", "usda", "usdc", "dae", "abc", "scn", "obj", "stl", "ply"]

    static func canPreview(_ ext: String) -> Bool {
        let e = ext.lowercased()
        return e == "gltf" || e == "glb" || sceneKit.contains(e) || MDLAsset.canImportFileExtension(e)
    }

    struct Failure: LocalizedError { let errorDescription: String? }

    static func load(_ url: URL) throws -> Loaded {
        let ext = url.pathExtension.lowercased()
        let content: SCNNode
        if ext == "gltf" || ext == "glb" { content = try node(GLTF.load(url)) }
        else if sceneKit.contains(ext) {
            guard let source = SCNSceneSource(url: url, options: [.convertToYUp: true, .checkConsistency: false]),
                  let s = source.scene(options: [.convertToYUp: true]) else { throw Failure(errorDescription: "This \(ext.uppercased()) file couldn't be read.") }
            content = adopt(s.rootNode)
        } else {
            let asset = MDLAsset(url: url)
            asset.loadTextures()
            guard asset.count > 0 else { throw Failure(errorDescription: "This \(ext.uppercased()) file couldn't be read.") }
            content = adopt(SCNScene(mdlAsset: asset).rootNode)
            if simd_distance(asset.upAxis, SIMD3(0, 0, 1)) < 0.01 { content.simdEulerAngles.x = -.pi / 2 }
        }
        // STL has no idea of "up", and almost everything that makes STL files (CAD, slicers, printers) means Z.
        if ext == "stl" { content.simdEulerAngles.x = -.pi / 2 }

        var triangles = 0, animated = false
        let plain = ext == "stl" || ext == "ply"
        content.enumerateHierarchy { n, _ in
            if !n.animationKeys.isEmpty || n.morpher != nil { animated = true }
            if let g = n.geometry, lacksNormals(g) { n.geometry = withNormals(g) }
            guard let g = n.geometry else { return }
            triangles += g.elements.reduce(0) { $0 + Self.triangles($1) }
            // Models with no colors of their own get clay, so their shape is easy to read.
            let colored = !g.sources(for: .color).isEmpty
            if g.materials.isEmpty || (plain && !colored) { g.materials = [clay()] }
        }
        guard triangles > 0 else { throw Failure(errorDescription: "There's nothing to show in this model.") }

        let scene = SCNScene()
        scene.rootNode.addChildNode(content)
        ViewerScene.light(scene)
        return Loaded(scene: scene, model: content, triangles: triangles, animated: animated)
    }

    /// Moves a loaded scene's nodes under one node of our own, so lights and the camera can be added beside them.
    private static func adopt(_ root: SCNNode) -> SCNNode {
        let n = SCNNode()
        for c in root.childNodes { c.removeFromParentNode(); n.addChildNode(c) }
        return n
    }

    private static func triangles(_ e: SCNGeometryElement) -> Int {
        switch e.primitiveType {
        case .triangles, .triangleStrip: return e.primitiveCount
        case .polygon: // OBJ files are mostly four-sided faces. The data starts with each face's number of corners.
            let n = e.primitiveCount, b = e.bytesPerIndex
            guard n > 0, [1, 2, 4].contains(b), e.data.count >= n * b else { return 0 }
            return e.data.withUnsafeBytes { raw in
                (0..<n).reduce(0) { sum, i in
                    let corners = b == 1 ? Int(raw[i]) : b == 2 ? Int(raw.loadUnaligned(fromByteOffset: i * 2, as: UInt16.self)) : Int(raw.loadUnaligned(fromByteOffset: i * 4, as: UInt32.self))
                    return sum + max(corners - 2, 0)
                }
            }
        default: return 0
        }
    }

    /// Many STL files leave every normal at zero, and some OBJ and PLY files have none. Either way nothing would catch the light, and the model would be solid black.
    private static func lacksNormals(_ g: SCNGeometry) -> Bool {
        guard g.elements.contains(where: { triangles($0) > 0 }) else { return false }
        guard let s = g.sources(for: .normal).first else { return true }
        guard s.usesFloatComponents, s.bytesPerComponent == 4, s.componentsPerVector == 3 else { return false }
        return s.data.withUnsafeBytes { raw in
            for i in 0..<s.vectorCount {
                let at = s.dataOffset + i * s.dataStride
                guard at + 12 <= raw.count else { break }
                for c in 0..<3 where raw.loadUnaligned(fromByteOffset: at + c * 4, as: Float.self) != 0 { return false }
            }
            return true
        }
    }

    private static func withNormals(_ g: SCNGeometry) -> SCNGeometry {
        let bare = SCNGeometry(sources: g.sources.filter { $0.semantic != .normal }, elements: g.elements)
        let mesh = MDLMesh(scnGeometry: bare)
        mesh.addNormals(withAttributeNamed: MDLVertexAttributeNormal, creaseThreshold: 0.5)
        let out = SCNGeometry(mdlMesh: mesh)
        out.materials = g.materials
        return out
    }

    private static func clay() -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = NSColor(calibratedWhite: 0.64, alpha: 1)
        m.metalness.contents = 0.0
        m.roughness.contents = 0.55
        m.isDoubleSided = true
        return m
    }

    // MARK: glTF

    private static func node(_ model: GLTFModel) -> SCNNode {
        // Each picture is decoded once, however many materials share it.
        let images = model.images.map { $0.flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) } }
        let materials = model.materials.map { material($0, images) }
        let root = SCNNode()
        for mesh in model.meshes where !mesh.indices.isEmpty {
            var sources = [SCNGeometrySource(vertices: mesh.positions.map { SCNVector3($0.x, $0.y, $0.z) }),
                           SCNGeometrySource(normals: mesh.normals.map { SCNVector3($0.x, $0.y, $0.z) })]
            if !mesh.uvs.isEmpty { sources.append(SCNGeometrySource(textureCoordinates: mesh.uvs.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) })) }
            if !mesh.colors.isEmpty {
                let data = mesh.colors.withUnsafeBufferPointer { Data(buffer: $0) }
                sources.append(SCNGeometrySource(data: data, semantic: .color, vectorCount: mesh.colors.count, usesFloatComponents: true,
                                                 componentsPerVector: 4, bytesPerComponent: 4, dataOffset: 0, dataStride: 16))
            }
            let element = SCNGeometryElement(indices: mesh.indices, primitiveType: .triangles)
            let g = SCNGeometry(sources: sources, elements: [element])
            g.materials = [mesh.material.map { materials[$0] } ?? clay()]
            let n = SCNNode(geometry: g)
            n.simdTransform = mesh.transform
            root.addChildNode(n)
        }
        return root
    }

    /// glTF colors are linear light. Reading them as sRGB made every color too dark.
    private static func color(_ c: SIMD3<Float>, _ alpha: Float = 1) -> NSColor {
        NSColor(cgColor: CGColor(colorSpace: CGColorSpace(name: CGColorSpace.linearSRGB)!, components: [CGFloat(c.x), CGFloat(c.y), CGFloat(c.z), CGFloat(alpha)])!)!
    }

    private static func material(_ g: GLTFModel.Material, _ images: [CGImage?]) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        func map(_ p: SCNMaterialProperty, _ image: Int?, _ channel: SCNColorMask = .all) -> Bool {
            guard let image, let picture = images[image] else { return false }
            p.contents = picture
            p.wrapS = .repeat; p.wrapT = .repeat
            p.mipFilter = .linear; p.maxAnisotropy = 8
            if channel != .all { p.textureComponents = channel }
            return true
        }
        let c = g.baseColor, rgb = SIMD3(c.x, c.y, c.z)
        if map(m.diffuse, g.baseColorImage) {
            if c != SIMD4(1, 1, 1, 1) { m.multiply.contents = color(rgb, c.w) }
        } else { m.diffuse.contents = color(rgb, c.w) }
        if map(m.metalness, g.metallicRoughnessImage, .blue) { m.metalness.intensity = CGFloat(g.metallic) } else { m.metalness.contents = CGFloat(g.metallic) }
        if map(m.roughness, g.metallicRoughnessImage, .green) { m.roughness.intensity = CGFloat(g.roughness) } else { m.roughness.contents = CGFloat(g.roughness) }
        if map(m.normal, g.normalImage) { m.normal.intensity = CGFloat(g.normalScale) }
        if map(m.ambientOcclusion, g.occlusionImage, .red) { m.ambientOcclusion.intensity = CGFloat(g.occlusionStrength) }
        if g.emissive != .zero, !map(m.emission, g.emissiveImage) { m.emission.contents = color(g.emissive) }
        m.isDoubleSided = g.doubleSided
        if g.blended || c.w < 1 { m.blendMode = .alpha; m.transparency = CGFloat(c.w) }
        return m
    }
}

/// The look of a product photo: a gray backdrop with a pool of light, softboxes around the model, and filmic tone mapping.
/// Everything is made in code, once, and nothing is drawn while the camera is still.
enum ViewerScene {
    /// The same in light and dark mode, so a model always looks the same, and both white and black ones stand out.
    static var backdrop: some View {
        GeometryReader { g in
            RadialGradient(colors: [Color(white: 0.46), Color(white: 0.30), Color(white: 0.15)], center: UnitPoint(x: 0.5, y: 0.46),
                           startRadius: 0, endRadius: hypot(g.size.width, g.size.height) * 0.58)
        }
    }

    static func light(_ scene: SCNScene) {
        scene.lightingEnvironment.contents = softboxes
        scene.lightingEnvironment.intensity = 0.3
    }

    /// What the model reflects: a dark room with a big light overhead, a key to the left of where the camera starts, a rim behind on the right,
    /// and a faint fill. Linear light, with the lamps far brighter than white. Drawn as the six sides of a cube.
    private static let softboxes: CGImage? = {
        let faces: [(Float, Float) -> SIMD3<Float>] = [{ SIMD3(1, -$1, -$0) }, { SIMD3(-1, -$1, $0) }, { SIMD3($0, 1, $1) },
                                                       { SIMD3($0, -1, -$1) }, { SIMD3($0, -$1, 1) }, { SIMD3(-$0, -$1, -1) }]
        let n = 128 // SceneKit takes a strip six times as tall as it is wide as a cube
        var px = [Float](repeating: 1, count: n * n * 6 * 4)
        for (f, direction) in faces.enumerated() {
            for y in 0..<n {
                for x in 0..<n {
                    let c = glow(simd_normalize(direction((Float(x) + 0.5) / Float(n) * 2 - 1, (Float(y) + 0.5) / Float(n) * 2 - 1)))
                    let i = ((f * n + y) * n + x) * 4
                    px[i] = c.x; px[i + 1] = c.y; px[i + 2] = c.z
                }
            }
        }
        let data = px.withUnsafeBytes { Data($0) }
        guard let provider = CGDataProvider(data: data as CFData), let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) else { return nil }
        return CGImage(width: n, height: n * 6, bitsPerComponent: 32, bitsPerPixel: 128, bytesPerRow: n * 16, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }()

    /// The light arriving from one direction. Angles are in degrees; the camera starts at about 34 around and 20 up.
    private static func glow(_ d: SIMD3<Float>) -> SIMD3<Float> {
        let el = asin(min(max(d.y, -1), 1)) * 180 / .pi, az = atan2(d.x, d.z) * 180 / .pi
        func edge(_ d: Float, _ soft: Float) -> Float { let t = min(max(0.5 - d / soft, 0), 1); return t * t * (3 - 2 * t) }
        /// A soft-edged rectangle of light.
        func box(_ a: Float, _ e: Float, _ width: Float, _ height: Float, _ soft: Float) -> Float {
            var d = abs(az - a).truncatingRemainder(dividingBy: 360); if d > 180 { d = 360 - d }
            return edge(d - width / 2, soft) * edge(abs(el - e) - height / 2, soft)
        }
        let room = SIMD3<Float>(1, 1, 1.04) * (0.16 + 0.30 * (el + 90) / 180)
        let top = SIMD3<Float>(repeating: edge(58 - el, 26) * 4.2)
        let key = SIMD3<Float>(1.03, 1, 0.94) * box(-26, 32, 62, 44, 16) * 7
        let rim = SIMD3<Float>(0.94, 0.98, 1.06) * box(190, 22, 34, 56, 12) * 6
        let fill = SIMD3<Float>(repeating: box(90, 12, 70, 40, 30) * 1.6)
        return room + top + key + rim + fill
    }

    static func expose(_ camera: SCNCamera) {
        camera.wantsHDR = true // filmic tone mapping: bright paint rolls off instead of clipping to white
        camera.wantsExposureAdaptation = false
    }
}

/// The SceneKit view, with an orbit camera of our own so the controls are the same for every model.
private struct ModelView: NSViewRepresentable {
    let loaded: Loaded
    let resets: Int
    func makeNSView(context: Context) -> OrbitView { OrbitView(loaded) }
    func updateNSView(_ v: OrbitView, context: Context) {
        if v.loaded !== loaded { v.show(loaded) }
        if v.resets != resets { v.resets = resets; v.reset() }
    }
}

final class OrbitView: SCNView {
    private(set) var loaded: Loaded
    var resets = 0
    private let eye = SCNNode()
    private var target = SIMD3<Float>(0, 0, 0), yaw: Float = 0, pitch: Float = 0, distance: Float = 1, radius: Float = 1
    private var home = (SIMD3<Float>(0, 0, 0), Float(0), Float(0), Float(1))

    init(_ l: Loaded) {
        loaded = l
        super.init(frame: .zero, options: nil)
        backgroundColor = .clear
        antialiasingMode = .multisampling4X
        allowsCameraControl = false
        autoenablesDefaultLighting = false
        // A still model is drawn only when the camera moves. Drawing every frame kept SceneKit and Core Animation
        // presenting frames for as long as the preview showed, with nothing on screen changing.
        rendersContinuously = false
        eye.camera = SCNCamera()
        eye.camera!.fieldOfView = 35
        ViewerScene.expose(eye.camera!)
        // The key light stays up and to the left of the camera, as if the model sat on a turntable. Its shadow map, like
        // everything else, is drawn only when the camera moves.
        let lamp = SCNNode(); lamp.light = SCNLight(); lamp.light!.type = .directional; lamp.light!.intensity = 600
        lamp.light!.castsShadow = true
        lamp.light!.automaticallyAdjustsShadowProjection = true
        lamp.light!.shadowMapSize = CGSize(width: 2048, height: 2048)
        lamp.light!.shadowSampleCount = 16; lamp.light!.shadowRadius = 9
        lamp.light!.shadowColor = NSColor(white: 0, alpha: 0.75)
        lamp.simdPosition = SIMD3(-2.2, 2.6, 0); lamp.simdLook(at: SIMD3(0, 0, -3))
        eye.addChildNode(lamp)
        show(l)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ l: Loaded) {
        loaded = l
        eye.removeFromParentNode()
        l.scene.rootNode.addChildNode(eye)
        scene = l.scene
        pointOfView = eye
        isPlaying = l.animated
        frameModel()
    }

    /// Fits the whole model in view, seen from a little above and to the front-right.
    private func frameModel() {
        var lo = SIMD3<Float>(repeating: .greatestFiniteMagnitude), hi = -lo
        loaded.model.enumerateHierarchy { n, _ in
            guard let g = n.geometry else { return }
            let (a, b) = g.boundingBox
            for i in 0..<8 {
                let p = SCNVector3(i & 1 == 0 ? a.x : b.x, i & 2 == 0 ? a.y : b.y, i & 4 == 0 ? a.z : b.z)
                let w = SIMD3<Float>(n.convertPosition(p, to: nil))
                lo = simd_min(lo, w); hi = simd_max(hi, w)
            }
        }
        if lo.x > hi.x { lo = .zero; hi = .zero }
        radius = max(simd_length(hi - lo) / 2, 0.0001)
        let fov = Float(eye.camera!.fieldOfView) * .pi / 180
        home = ((lo + hi) / 2, 0.6, 0.35, radius / sin(fov / 2) * 1.1)
        reset()
    }

    func reset() { (target, yaw, pitch, distance) = home; place() }

    private func place() {
        let dir = SIMD3(cos(pitch) * sin(yaw), sin(pitch), cos(pitch) * cos(yaw))
        eye.simdPosition = target + dir * distance
        eye.simdLook(at: target, up: SIMD3(0, 1, 0), localFront: SIMD3(0, 0, -1))
        eye.camera!.zNear = Double(max(distance - radius * 2, distance * 0.01))
        eye.camera!.zFar = Double(distance + radius * 4)
    }

    // The file list keeps the keyboard, so arrow keys still move the selection.
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with e: NSEvent) { if e.clickCount == 2 { reset() } }
    override func mouseDragged(with e: NSEvent) {
        if e.modifierFlags.contains(.option) || e.modifierFlags.contains(.shift) { pan(e) } else { orbit(e) }
    }
    override func rightMouseDown(with e: NSEvent) {}
    override func rightMouseDragged(with e: NSEvent) { pan(e) }
    override func otherMouseDown(with e: NSEvent) {}
    override func otherMouseDragged(with e: NSEvent) { pan(e) }
    override func scrollWheel(with e: NSEvent) {
        let dy = Float(e.scrollingDeltaY) * (e.hasPreciseScrollingDeltas ? 0.01 : 0.1)
        zoom(exp(-dy))
    }
    override func magnify(with e: NSEvent) { zoom(1 / max(1 + Float(e.magnification), 0.1)) }

    private func orbit(_ e: NSEvent) {
        yaw -= Float(e.deltaX) * 0.01
        pitch = min(max(pitch + Float(e.deltaY) * 0.01, -1.55), 1.55)
        place()
    }
    private func pan(_ e: NSEvent) {
        let fov = Float(eye.camera!.fieldOfView) * .pi / 180
        let perPoint = 2 * distance * tan(fov / 2) / Float(max(bounds.height, 1))
        target -= eye.simdWorldRight * Float(e.deltaX) * perPoint
        target += eye.simdWorldUp * Float(e.deltaY) * perPoint
        place()
    }
    private func zoom(_ by: Float) {
        distance = min(max(distance * by, radius * 0.02), radius * 200)
        place()
    }
}
