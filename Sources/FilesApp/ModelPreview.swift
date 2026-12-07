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
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 9))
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
            guard let g = n.geometry else { return }
            triangles += g.elements.reduce(0) { $0 + ($1.primitiveType == .triangles || $1.primitiveType == .triangleStrip ? $1.primitiveCount : 0) }
            // Models with no colors of their own get clay, so their shape is easy to read.
            let colored = !g.sources(for: .color).isEmpty
            if g.materials.isEmpty || (plain && !colored) { g.materials = [clay()] }
        }
        guard triangles > 0 else { throw Failure(errorDescription: "There's nothing to show in this model.") }

        let scene = SCNScene()
        scene.rootNode.addChildNode(content)
        scene.lightingEnvironment.contents = environment()
        scene.lightingEnvironment.intensity = 1.2
        let ambient = SCNNode(); ambient.light = SCNLight(); ambient.light!.type = .ambient; ambient.light!.intensity = 250
        scene.rootNode.addChildNode(ambient)
        return Loaded(scene: scene, model: content, triangles: triangles, animated: animated)
    }

    /// Moves a loaded scene's nodes under one node of our own, so lights and the camera can be added beside them.
    private static func adopt(_ root: SCNNode) -> SCNNode {
        let n = SCNNode()
        for c in root.childNodes { c.removeFromParentNode(); n.addChildNode(c) }
        return n
    }

    private static func clay() -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = NSColor(calibratedWhite: 0.72, alpha: 1)
        m.metalness.contents = 0.0
        m.roughness.contents = 0.55
        m.isDoubleSided = true
        return m
    }

    /// A soft studio sky for physically based materials to reflect; without one, metal looks black.
    private static func environment() -> NSImage {
        let size = NSSize(width: 256, height: 128)
        return NSImage(size: size, flipped: false) { r in
            NSGradient(colors: [NSColor(white: 0.25, alpha: 1), NSColor(white: 0.55, alpha: 1), NSColor(white: 0.95, alpha: 1), NSColor(white: 1, alpha: 1)],
                       atLocations: [0, 0.45, 0.6, 1], colorSpace: .deviceGray)?.draw(in: r, angle: 90)
            return true
        }
    }

    // MARK: glTF

    private static func node(_ model: GLTFModel) -> SCNNode {
        let materials = model.materials.map(material)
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

    private static func material(_ g: GLTFModel.Material) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        let c = g.baseColor
        let tint = NSColor(srgbRed: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: CGFloat(c.w))
        if let d = g.baseColorImage, let image = NSImage(data: d) {
            m.diffuse.contents = image
            if c != SIMD4(1, 1, 1, 1) { m.multiply.contents = tint }
            m.diffuse.wrapS = .repeat; m.diffuse.wrapT = .repeat
        } else { m.diffuse.contents = tint }
        m.metalness.contents = CGFloat(g.metallic)
        m.roughness.contents = CGFloat(g.roughness)
        if g.emissive != .zero { m.emission.contents = NSColor(srgbRed: CGFloat(g.emissive.x), green: CGFloat(g.emissive.y), blue: CGFloat(g.emissive.z), alpha: 1) }
        m.isDoubleSided = g.doubleSided
        if g.blended || c.w < 1 { m.blendMode = .alpha; m.transparency = CGFloat(c.w) }
        return m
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
        let key = SCNNode(); key.light = SCNLight(); key.light!.type = .directional; key.light!.intensity = 900
        key.simdPosition = SIMD3(0.5, 1, 0); key.simdLook(at: SIMD3(0, 0, -3))
        eye.addChildNode(key)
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
