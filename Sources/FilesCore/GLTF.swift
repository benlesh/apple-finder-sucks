// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation
import simd

/// Reads glTF 2.0 files (.gltf and .glb) into flat triangle meshes for the 3D preview.
/// macOS has no reader for glTF, so this one covers what a preview needs: meshes, the node tree,
/// and materials with their texture maps. Every offset is checked, because the file can be anything.
public struct GLTFModel: Sendable {
    /// Colors are linear light, as glTF stores them. Pictures are positions in `images`.
    public struct Material: Sendable {
        public var baseColor = SIMD4<Float>(1, 1, 1, 1)
        public var metallic: Float = 1
        public var roughness: Float = 1
        public var emissive = SIMD3<Float>(0, 0, 0)
        public var doubleSided = false
        public var blended = false
        public var baseColorImage: Int?
        /// Green is roughness and blue is metalness.
        public var metallicRoughnessImage: Int?
        public var normalImage: Int?
        public var normalScale: Float = 1
        /// Red is how much surrounding light gets in.
        public var occlusionImage: Int?
        public var occlusionStrength: Float = 1
        public var emissiveImage: Int?
    }
    public struct Mesh: Sendable {
        public var positions: [SIMD3<Float>]
        public var normals: [SIMD3<Float>]
        public var uvs: [SIMD2<Float>]
        public var colors: [SIMD4<Float>]
        /// Three per triangle.
        public var indices: [UInt32]
        /// Where the mesh sits in the scene, with every parent node's transform applied.
        public var transform: simd_float4x4
        public var material: Int?
    }
    public var meshes: [Mesh] = []
    public var materials: [Material] = []
    /// The encoded pictures (PNG, JPEG and so on) the materials use, read once each. Nil where one is missing or unreadable.
    public var images: [Data?] = []
    public var triangles: Int { meshes.reduce(0) { $0 + $1.indices.count / 3 } }
}

public enum GLTFError: Error, Equatable, LocalizedError {
    case notGLTF, unsupported(String), damaged(String)
    public var errorDescription: String? {
        switch self {
        case .notGLTF: "This isn't a glTF file."
        case .unsupported(let what): "This file uses \(what), which the preview can't show yet."
        case .damaged(let why): "This file looks damaged (\(why))."
        }
    }
}

public enum GLTF {
    /// Reads a .gltf or .glb file. Buffers and pictures it names must sit in the same folder or below it.
    public static func load(_ url: URL) throws -> GLTFModel {
        try parse(Data(contentsOf: url, options: .mappedIfSafe), folder: url.deletingLastPathComponent())
    }

    public static func parse(_ data: Data, folder: URL?) throws -> GLTFModel {
        var json = data, bin: Data?
        if data.count >= 12, u32(data, 0) == 0x4654_6C67 {  // "glTF"
            guard u32(data, 4) == 2 else { throw GLTFError.unsupported("glTF version \(u32(data, 4))") }
            let total = min(Int(u32(data, 8)), data.count)
            var at = 12, found: Data?
            while at + 8 <= total {
                let length = Int(u32(data, at)), type = u32(data, at + 4)
                guard length >= 0, at + 8 + length <= total else { throw GLTFError.damaged("a chunk runs past the end") }
                let chunk = data.subdata(in: data.startIndex + at + 8 ..< data.startIndex + at + 8 + length)
                if type == 0x4E4F_534A, found == nil { found = chunk }  // "JSON"
                else if type == 0x004E_4942, bin == nil { bin = chunk }  // "BIN\0"
                at += 8 + ((length + 3) & ~3)
            }
            guard let found else { throw GLTFError.damaged("no JSON chunk") }
            json = found
        }
        let doc: Document
        do { doc = try JSONDecoder().decode(Document.self, from: json) } catch { throw GLTFError.notGLTF }
        guard doc.asset?.version?.hasPrefix("2") == true else { throw GLTFError.unsupported("a glTF version other than 2.0") }
        let known: Set<String> = ["KHR_materials_unlit", "KHR_texture_transform", "KHR_mesh_quantization", "KHR_materials_emissive_strength"]
        if let needed = doc.extensionsRequired?.first(where: { !known.contains($0) }) {
            throw GLTFError.unsupported(needed.contains("draco") ? "Draco compression" : needed.contains("meshopt") ? "meshopt compression" : needed)
        }
        var reader = Reader(doc: doc, bin: bin, folder: folder)
        return try reader.model()
    }

    static func u32(_ d: Data, _ at: Int) -> UInt32 {
        d.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: UInt32.self) }.littleEndian
    }
}

// MARK: - The JSON

private struct Document: Decodable {
    struct Asset: Decodable { var version: String? }
    struct Buffer: Decodable { var uri: String?; var byteLength: Int }
    struct View: Decodable { var buffer: Int; var byteOffset: Int?; var byteLength: Int; var byteStride: Int? }
    struct Accessor: Decodable { var bufferView: Int?; var byteOffset: Int?; var componentType: Int; var normalized: Bool?; var count: Int; var type: String }
    struct Primitive: Decodable { var attributes: [String: Int]; var indices: Int?; var material: Int?; var mode: Int? }
    struct Mesh: Decodable { var primitives: [Primitive] }
    struct Node: Decodable {
        var children: [Int]?; var mesh: Int?; var matrix: [Float]?
        var translation: [Float]?; var rotation: [Float]?; var scale: [Float]?
    }
    struct Scene: Decodable { var nodes: [Int]? }
    struct TextureRef: Decodable { var index: Int; var scale: Float?; var strength: Float? }
    struct PBR: Decodable { var baseColorFactor: [Float]?; var baseColorTexture: TextureRef?; var metallicRoughnessTexture: TextureRef?; var metallicFactor: Float?; var roughnessFactor: Float? }
    struct Material: Decodable {
        var pbrMetallicRoughness: PBR?; var normalTexture: TextureRef?; var occlusionTexture: TextureRef?; var emissiveTexture: TextureRef?
        var emissiveFactor: [Float]?; var doubleSided: Bool?; var alphaMode: String?
    }
    struct Texture: Decodable { var source: Int? }
    struct Image: Decodable { var uri: String?; var bufferView: Int? }

    var asset: Asset?
    var extensionsRequired: [String]?
    var buffers: [Buffer]?
    var bufferViews: [View]?
    var accessors: [Accessor]?
    var meshes: [Mesh]?
    var nodes: [Node]?
    var scenes: [Scene]?
    var scene: Int?
    var materials: [Material]?
    var textures: [Texture]?
    var images: [Image]?
}

// MARK: - Reading

private struct Reader {
    let doc: Document
    let bin: Data?
    let folder: URL?
    private var buffers: [Int: Data] = [:]

    init(doc: Document, bin: Data?, folder: URL?) { self.doc = doc; self.bin = bin; self.folder = folder }

    mutating func model() throws -> GLTFModel {
        var out = GLTFModel()
        out.images = Array(repeating: nil, count: doc.images?.count ?? 0)
        for m in doc.materials ?? [] { out.materials.append(material(m, &out.images)) }
        let nodes = doc.nodes ?? []
        let roots: [Int]
        if let s = doc.scenes?[safe: doc.scene ?? 0], let n = s.nodes { roots = n }
        else {
            // No scene: show every node that isn't something else's child.
            let children = Set(nodes.flatMap { $0.children ?? [] })
            roots = nodes.indices.filter { !children.contains($0) }
        }
        var seen = Set<Int>()
        var stack = roots.reversed().map { ($0, matrix_identity_float4x4) }
        while let next = stack.popLast() {
            let (i, parent) = next
            guard let node = nodes[safe: i], seen.insert(i).inserted else { continue }
            let world = parent * local(node)
            if let m = node.mesh {
                guard let mesh = doc.meshes?[safe: m] else { throw GLTFError.damaged("a node names a missing mesh") }
                for p in mesh.primitives { if var piece = try primitive(p) { piece.transform = world; out.meshes.append(piece) } }
            }
            stack += (node.children ?? []).reversed().map { ($0, world) }
        }
        return out
    }

    private func local(_ n: Document.Node) -> simd_float4x4 {
        if let m = n.matrix, m.count == 16 {
            return simd_float4x4(columns: (SIMD4(m[0], m[1], m[2], m[3]), SIMD4(m[4], m[5], m[6], m[7]), SIMD4(m[8], m[9], m[10], m[11]), SIMD4(m[12], m[13], m[14], m[15])))
        }
        var t = matrix_identity_float4x4, r = matrix_identity_float4x4, s = matrix_identity_float4x4
        if let v = n.translation, v.count == 3 { t.columns.3 = SIMD4(v[0], v[1], v[2], 1) }
        if let q = n.rotation, q.count == 4, simd_length(SIMD4(q[0], q[1], q[2], q[3])) > 0 {
            r = simd_float4x4(simd_normalize(simd_quatf(ix: q[0], iy: q[1], iz: q[2], r: q[3])))
        }
        if let v = n.scale, v.count == 3 { s = simd_float4x4(diagonal: SIMD4(v[0], v[1], v[2], 1)) }
        return t * r * s
    }

    private mutating func material(_ m: Document.Material, _ images: inout [Data?]) -> GLTFModel.Material {
        var out = GLTFModel.Material()
        let pbr = m.pbrMetallicRoughness
        if let c = pbr?.baseColorFactor, c.count == 4 { out.baseColor = SIMD4(c[0], c[1], c[2], c[3]) }
        out.metallic = pbr?.metallicFactor ?? 1
        out.roughness = pbr?.roughnessFactor ?? 1
        if let e = m.emissiveFactor, e.count == 3 { out.emissive = SIMD3(e[0], e[1], e[2]) }
        out.doubleSided = m.doubleSided ?? false
        out.blended = m.alphaMode == "BLEND"
        out.baseColorImage = picture(pbr?.baseColorTexture, &images)
        out.metallicRoughnessImage = picture(pbr?.metallicRoughnessTexture, &images)
        out.normalImage = picture(m.normalTexture, &images)
        out.normalScale = m.normalTexture?.scale ?? 1
        out.occlusionImage = picture(m.occlusionTexture, &images)
        out.occlusionStrength = m.occlusionTexture?.strength ?? 1
        out.emissiveImage = picture(m.emissiveTexture, &images)
        return out
    }

    /// Reads a texture's picture the first time a material uses it. A missing or unreadable one leaves the plain color, rather than failing the whole model.
    private mutating func picture(_ t: Document.TextureRef?, _ images: inout [Data?]) -> Int? {
        guard let t, let s = doc.textures?[safe: t.index]?.source, let image = doc.images?[safe: s] else { return nil }
        if images[s] == nil { images[s] = try? imageData(image) }
        return images[s] == nil ? nil : s
    }

    private mutating func imageData(_ i: Document.Image) throws -> Data? {
        if let v = i.bufferView { return try viewData(v) }
        if let uri = i.uri { return try load(uri) }
        return nil
    }

    private mutating func primitive(_ p: Document.Primitive) throws -> GLTFModel.Mesh? {
        let mode = p.mode ?? 4
        guard [4, 5, 6].contains(mode), let pa = p.attributes["POSITION"] else { return nil }  // Points and lines aren't shown.
        let positions = try vec3(floats(pa, width: 3))
        var normals = try p.attributes["NORMAL"].map { try vec3(floats($0, width: 3)) } ?? []
        var uvs = try p.attributes["TEXCOORD_0"].map { try vec2(floats($0, width: 2)) } ?? []
        var colors: [SIMD4<Float>] = []
        if let c = p.attributes["COLOR_0"], let a = doc.accessors?[safe: c] {
            let w = a.type == "VEC3" ? 3 : 4
            colors = try vec4(floats(c, width: w), width: w)
        }
        if normals.count != positions.count { normals = [] }
        if uvs.count != positions.count { uvs = [] }
        if colors.count != positions.count { colors = [] }
        var list = try p.indices.map { try ints($0) } ?? Array(0..<UInt32(positions.count))
        guard list.allSatisfy({ Int($0) < positions.count }) else { throw GLTFError.damaged("an index points past the vertices") }
        if mode == 5 { list = strip(list) } else if mode == 6 { list = fan(list) }
        list.removeLast(list.count % 3)
        if normals.isEmpty { normals = smoothNormals(positions, list) }
        return .init(positions: positions, normals: normals, uvs: uvs, colors: colors, indices: list, transform: matrix_identity_float4x4,
                     material: p.material.flatMap { (doc.materials?.indices.contains($0) ?? false) ? $0 : nil })
    }

    private func strip(_ s: [UInt32]) -> [UInt32] {
        guard s.count >= 3 else { return [] }
        var out: [UInt32] = []
        out.reserveCapacity((s.count - 2) * 3)
        for i in 0..<s.count - 2 {
            // Every other triangle in a strip turns the other way, so swap two corners to keep them all facing out.
            if i % 2 == 0 { out += [s[i], s[i + 1], s[i + 2]] } else { out += [s[i + 1], s[i], s[i + 2]] }
        }
        return out
    }
    private func fan(_ s: [UInt32]) -> [UInt32] {
        guard s.count >= 3 else { return [] }
        var out: [UInt32] = []
        out.reserveCapacity((s.count - 2) * 3)
        for i in 1..<s.count - 1 { out += [s[0], s[i], s[i + 1]] }
        return out
    }

    // MARK: Accessors

    private static func components(_ type: String) -> Int? { ["SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT2": 4, "MAT3": 9, "MAT4": 16][type] }
    private static func bytes(_ componentType: Int) -> Int? { [5120: 1, 5121: 1, 5122: 2, 5123: 2, 5125: 4, 5126: 4][componentType] }

    /// The accessor's bytes, the offset of its first element, and the distance between elements.
    private mutating func layout(_ index: Int) throws -> (Document.Accessor, Data?, Int, Int) {
        guard let a = doc.accessors?[safe: index] else { throw GLTFError.damaged("a missing accessor") }
        guard let n = Self.components(a.type), let size = Self.bytes(a.componentType), a.count >= 0 else { throw GLTFError.damaged("an unknown accessor type") }
        guard let v = a.bufferView else { return (a, nil, 0, n * size) }  // No view means all zeros.
        guard let view = doc.bufferViews?[safe: v] else { throw GLTFError.damaged("a missing buffer view") }
        let data = try viewData(v), stride = view.byteStride ?? n * size, start = a.byteOffset ?? 0
        guard start >= 0, stride >= n * size, a.count == 0 || start + (a.count - 1) * stride + n * size <= data.count else {
            throw GLTFError.damaged("an accessor runs past its buffer")
        }
        return (a, data, start, stride)
    }

    private mutating func floats(_ index: Int, width: Int) throws -> [Float] {
        let (a, data, start, stride) = try layout(index)
        guard Self.components(a.type) == width else { throw GLTFError.damaged("an attribute has the wrong shape") }
        guard let data else { return Array(repeating: 0, count: a.count * width) }
        let size = Self.bytes(a.componentType)!, norm = a.normalized ?? (a.componentType != 5126)
        var out = [Float](); out.reserveCapacity(a.count * width)
        data.withUnsafeBytes { raw in
            for e in 0..<a.count {
                for c in 0..<width {
                    let at = start + e * stride + c * size
                    let v: Float = switch a.componentType {
                    case 5126: raw.loadUnaligned(fromByteOffset: at, as: Float.self)
                    case 5120: norm ? max(Float(raw.loadUnaligned(fromByteOffset: at, as: Int8.self)) / 127, -1) : Float(raw.loadUnaligned(fromByteOffset: at, as: Int8.self))
                    case 5121: norm ? Float(raw.load(fromByteOffset: at, as: UInt8.self)) / 255 : Float(raw.load(fromByteOffset: at, as: UInt8.self))
                    case 5122: norm ? max(Float(raw.loadUnaligned(fromByteOffset: at, as: Int16.self)) / 32767, -1) : Float(raw.loadUnaligned(fromByteOffset: at, as: Int16.self))
                    case 5123: norm ? Float(raw.loadUnaligned(fromByteOffset: at, as: UInt16.self)) / 65535 : Float(raw.loadUnaligned(fromByteOffset: at, as: UInt16.self))
                    default: norm ? Float(raw.loadUnaligned(fromByteOffset: at, as: UInt32.self)) / Float(UInt32.max) : Float(raw.loadUnaligned(fromByteOffset: at, as: UInt32.self))
                    }
                    out.append(v)
                }
            }
        }
        return out
    }

    private mutating func ints(_ index: Int) throws -> [UInt32] {
        let (a, data, start, stride) = try layout(index)
        guard a.type == "SCALAR", [5121, 5123, 5125].contains(a.componentType) else { throw GLTFError.damaged("indices of the wrong type") }
        guard let data else { return Array(repeating: 0, count: a.count) }
        var out = [UInt32](); out.reserveCapacity(a.count)
        data.withUnsafeBytes { raw in
            for e in 0..<a.count {
                let at = start + e * stride
                let v: UInt32 = switch a.componentType {
                case 5121: UInt32(raw.load(fromByteOffset: at, as: UInt8.self))
                case 5123: UInt32(raw.loadUnaligned(fromByteOffset: at, as: UInt16.self))
                default: raw.loadUnaligned(fromByteOffset: at, as: UInt32.self)
                }
                out.append(v)
            }
        }
        return out
    }

    // MARK: Buffers

    private mutating func viewData(_ index: Int) throws -> Data {
        guard let v = doc.bufferViews?[safe: index] else { throw GLTFError.damaged("a missing buffer view") }
        let b = try buffer(v.buffer), start = v.byteOffset ?? 0
        guard start >= 0, v.byteLength >= 0, start + v.byteLength <= b.count else { throw GLTFError.damaged("a buffer view runs past its buffer") }
        return b.subdata(in: b.startIndex + start ..< b.startIndex + start + v.byteLength)
    }

    private mutating func buffer(_ index: Int) throws -> Data {
        if let b = buffers[index] { return b }
        guard let info = doc.buffers?[safe: index] else { throw GLTFError.damaged("a missing buffer") }
        let data: Data
        if let uri = info.uri { data = try load(uri) }
        else if index == 0, let bin { data = bin }
        else { throw GLTFError.damaged("a buffer with no data") }
        guard data.count >= info.byteLength else { throw GLTFError.damaged("a buffer is shorter than it says") }
        buffers[index] = data
        return data
    }

    /// Reads a data: URI, or a file next to the model. Never anything outside the model's folder, and never the network.
    private func load(_ uri: String) throws -> Data {
        if uri.hasPrefix("data:") {
            guard let comma = uri.firstIndex(of: ","), uri[..<comma].hasSuffix(";base64"),
                  let d = Data(base64Encoded: String(uri[uri.index(after: comma)...]), options: .ignoreUnknownCharacters) else { throw GLTFError.damaged("a data URI that can't be read") }
            return d
        }
        guard !uri.contains(":"), let folder, let name = uri.removingPercentEncoding else { throw GLTFError.unsupported("files from the internet") }
        let root = folder.standardizedFileURL.resolvingSymlinksInPath().path
        let file = folder.appendingPathComponent(name).standardizedFileURL.resolvingSymlinksInPath()
        guard file.path.hasPrefix(root.hasSuffix("/") ? root : root + "/") else { throw GLTFError.unsupported("files outside the model's folder") }
        do { return try Data(contentsOf: file, options: .mappedIfSafe) } catch { throw GLTFError.damaged("\(file.lastPathComponent) is missing") }
    }
}

/// Normals for meshes that don't bring their own, averaged from the faces around each vertex.
func smoothNormals(_ p: [SIMD3<Float>], _ idx: [UInt32]) -> [SIMD3<Float>] {
    var n = [SIMD3<Float>](repeating: .zero, count: p.count)
    var i = 0
    while i + 2 < idx.count {
        let a = Int(idx[i]), b = Int(idx[i + 1]), c = Int(idx[i + 2])
        let f = simd_cross(p[b] - p[a], p[c] - p[a])
        n[a] += f; n[b] += f; n[c] += f
        i += 3
    }
    return n.map { simd_length($0) > 0 ? simd_normalize($0) : SIMD3(0, 1, 0) }
}

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
private func vec2(_ f: [Float]) -> [SIMD2<Float>] { stride(from: 0, to: f.count - 1, by: 2).map { SIMD2(f[$0], f[$0 + 1]) } }
private func vec3(_ f: [Float]) -> [SIMD3<Float>] { stride(from: 0, to: f.count - 2, by: 3).map { SIMD3(f[$0], f[$0 + 1], f[$0 + 2]) } }
private func vec4(_ f: [Float], width: Int) -> [SIMD4<Float>] {
    width == 4 ? stride(from: 0, to: f.count - 3, by: 4).map { SIMD4(f[$0], f[$0 + 1], f[$0 + 2], f[$0 + 3]) } : vec3(f).map { SIMD4($0, 1) }
}
