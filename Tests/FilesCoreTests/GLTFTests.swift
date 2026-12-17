// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation
import Testing
@testable import FilesCore

/// One triangle: three float positions, then three 16-bit indices.
private func triangleBytes() -> Data {
    var d = Data()
    for f: Float in [0, 0, 0, 1, 0, 0, 0, 1, 0] { withUnsafeBytes(of: f.bitPattern.littleEndian) { d.append(contentsOf: $0) } }
    for i: UInt16 in [0, 1, 2] { withUnsafeBytes(of: i.littleEndian) { d.append(contentsOf: $0) } }
    d.append(contentsOf: [0, 0])  // Pads to 44 bytes.
    return d
}

private func json(uri: String?, extra: String = "", node: String = #"{"mesh": 0, "translation": [5, 0, 0]}"#, count: Int = 3) -> String {
    let buffer = uri.map { #"{"uri": "\#($0)", "byteLength": 44}"# } ?? #"{"byteLength": 44}"#
    return """
    {"asset": {"version": "2.0"}, \(extra)
     "scene": 0, "scenes": [{"nodes": [0]}],
     "nodes": [\(node)],
     "meshes": [{"primitives": [{"attributes": {"POSITION": 0}, "indices": 1, "material": 0}]}],
     "materials": [{"pbrMetallicRoughness": {"baseColorFactor": [1, 0, 0, 1], "metallicFactor": 0}}],
     "buffers": [\(buffer)],
     "bufferViews": [{"buffer": 0, "byteOffset": 0, "byteLength": 36}, {"buffer": 0, "byteOffset": 36, "byteLength": 6}],
     "accessors": [{"bufferView": 0, "componentType": 5126, "count": \(count), "type": "VEC3"},
                   {"bufferView": 1, "componentType": 5123, "count": 3, "type": "SCALAR"}]}
    """
}

private func glb(_ json: String, bin: Data) -> Data {
    var j = Data(json.utf8); while j.count % 4 != 0 { j.append(0x20) }
    var out = Data()
    func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { out.append(contentsOf: $0) } }
    u32(0x4654_6C67); u32(2); u32(UInt32(12 + 8 + j.count + 8 + bin.count))
    u32(UInt32(j.count)); u32(0x4E4F_534A); out.append(j)
    u32(UInt32(bin.count)); u32(0x004E_4942); out.append(bin)
    return out
}

@Suite struct GLTFReading {
    @Test func readsEveryTextureMapOnce() throws {
        let maps = #""textures": [{"source": 0}, {"source": 1}, {"source": 2}], "images": [{"uri": "data:;base64,AQ=="}, {"uri": "data:;base64,Ag=="}, {"uri": "gone.png"}],"#
        var text = json(uri: "data:;base64," + triangleBytes().base64EncodedString(), extra: maps)
        text = text.replacingOccurrences(of: #""metallicFactor": 0}}"#, with: #""metallicFactor": 0.5, "baseColorTexture": {"index": 0}, "metallicRoughnessTexture": {"index": 1}}, "occlusionTexture": {"index": 1, "strength": 0.75}, "normalTexture": {"index": 0, "scale": 0.8}, "emissiveTexture": {"index": 2}}"#)
        let m = try GLTF.parse(Data(text.utf8), folder: FileManager.default.temporaryDirectory), a = m.materials[0]
        #expect(m.images == [Data([1]), Data([2]), nil])
        #expect(a.baseColorImage == 0 && a.metallicRoughnessImage == 1 && a.occlusionImage == 1 && a.normalImage == 0)
        #expect(a.occlusionStrength == 0.75 && a.normalScale == 0.8)
        #expect(a.emissiveImage == nil) // a missing picture leaves the plain color
    }

    @Test func embeddedBuffer() throws {
        let m = try GLTF.parse(Data(json(uri: "data:application/octet-stream;base64," + triangleBytes().base64EncodedString()).utf8), folder: nil)
        #expect(m.meshes.count == 1 && m.triangles == 1)
        let mesh = m.meshes[0]
        #expect(mesh.positions == [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0)])
        #expect(mesh.indices == [0, 1, 2])
        #expect(mesh.normals.allSatisfy { $0 == SIMD3(0, 0, 1) }, "made from the face, since the file has none")
        #expect(mesh.transform.columns.3 == SIMD4(5, 0, 0, 1))
        #expect(m.materials[0].baseColor == SIMD4(1, 0, 0, 1) && m.materials[0].metallic == 0)
    }

    @Test func binaryFile() throws {
        let m = try GLTF.parse(glb(json(uri: nil), bin: triangleBytes()), folder: nil)
        #expect(m.triangles == 1)
    }

    @Test func bufferBesideTheFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gltf-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try triangleBytes().write(to: dir.appendingPathComponent("tri angle.bin"))
        try Data(json(uri: "tri%20angle.bin").utf8).write(to: dir.appendingPathComponent("model.gltf"))
        #expect(try GLTF.load(dir.appendingPathComponent("model.gltf")).triangles == 1)
        // Never reads outside the model's folder, or from the network.
        try Data(json(uri: "../outside.bin").utf8).write(to: dir.appendingPathComponent("escape.gltf"))
        #expect(throws: GLTFError.unsupported("files outside the model's folder")) { try GLTF.load(dir.appendingPathComponent("escape.gltf")) }
        #expect(throws: GLTFError.unsupported("files from the internet")) { try GLTF.parse(Data(json(uri: "https://example.com/a.bin").utf8), folder: dir) }
    }

    @Test func childNodesTakeTheirParentsTransform() throws {
        let nodes = #"{"children": [1], "scale": [2, 2, 2]}, {"mesh": 0, "translation": [1, 0, 0]}"#
        let m = try GLTF.parse(Data(json(uri: "data:;base64," + triangleBytes().base64EncodedString(), node: nodes).utf8), folder: nil)
        #expect(m.meshes.count == 1 && m.meshes[0].transform.columns.3 == SIMD4(2, 0, 0, 1))
        // A node that is its own child is shown once, not forever.
        let loop = #"{"children": [0], "mesh": 0}"#
        #expect(try GLTF.parse(Data(json(uri: "data:;base64," + triangleBytes().base64EncodedString(), node: loop).utf8), folder: nil).meshes.count == 1)
    }

    @Test func badFilesThrowInsteadOfCrashing() {
        let data = "data:;base64," + triangleBytes().base64EncodedString()
        #expect(throws: GLTFError.damaged("an accessor runs past its buffer")) { try GLTF.parse(Data(json(uri: data, count: 900).utf8), folder: nil) }
        #expect(throws: GLTFError.unsupported("Draco compression")) {
            try GLTF.parse(Data(json(uri: data, extra: #""extensionsRequired": ["KHR_draco_mesh_compression"],"#).utf8), folder: nil)
        }
        #expect(throws: GLTFError.notGLTF) { try GLTF.parse(Data("not json".utf8), folder: nil) }
        #expect(throws: GLTFError.damaged("a chunk runs past the end")) { try GLTF.parse(glb(json(uri: nil), bin: triangleBytes()).prefix(40), folder: nil) }
    }

    @Test func modelFilesAreTheirOwnKind() {
        for e in ["glb", "GLTF", "obj", "stl", "ply", "usdz", "fbx", "dae"] { #expect(FileKind.from(extension: e) == .model) }
        #expect(FileItem(path: "/t/robot.glb", isDirectory: false, size: 1, modified: Date()).kindName == "glTF binary 3D model")
        #expect(FileItem(path: "/t/bracket.stl", isDirectory: false, size: 1, modified: Date()).kindName == "STL 3D model")
    }
}
