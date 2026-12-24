//
//  CameraRenderer.swift
//  StrayScanner
//
//  Created by Kenneth Blomqvist on 12/20/20.
//  Copyright © 2020 Stray Robots. All rights reserved.
//

import Foundation
import Metal
import ARKit

let vertexData: [Float] = [
    -1.0, -1.0, 1.0, 1.0,
     1.0, -1.0, 1.0, 0.0,
    -1.0,  1.0, 0.0, 1.0,
     1.0,  1.0, 0.0, 0.0
]

class CameraRenderer {
    private let device: MTLDevice
    private let layer: CAMetalLayer
    private let vertexBuffer: MTLBuffer
    private let pipelineState: MTLRenderPipelineState
    private let commandQueue: MTLCommandQueue
    private let textureCache: CVMetalTextureCache
    private let emptyDepthTexture: MTLTexture

    /// 0 shows only the camera image, 1 only the depth map.
    public var depthOpacity: Float = 0.0

    init(layer: CAMetalLayer) {
        self.layer = layer
        device = MTLCreateSystemDefaultDevice()!
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.framebufferOnly = true

        let dataSize = vertexData.count * MemoryLayout<Float>.size
        vertexBuffer = device.makeBuffer(bytes: vertexData, length: dataSize, options: [])!
        commandQueue = device.makeCommandQueue()!

        var cache: CVMetalTextureCache!
        CVMetalTextureCacheCreate(nil, nil, device, nil, &cache)
        textureCache = cache

        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: 1, height: 1, mipmapped: false)
        emptyDepthTexture = device.makeTexture(descriptor: descriptor)!

        pipelineState = CameraRenderer.makePipelineState(device: device, pixelFormat: layer.pixelFormat)
    }

    func render(frame: ARFrame) {
        guard let textureY = createTexture(fromPixelBuffer: frame.capturedImage, pixelFormat: .r8Unorm, planeIndex: 0),
              let textureCbCr = createTexture(fromPixelBuffer: frame.capturedImage, pixelFormat: .rg8Unorm, planeIndex: 1) else { return }
        // The first frames of a session can come without depth.
        let depthTexture = frame.sceneDepth.flatMap {
            createTexture(fromPixelBuffer: $0.depthMap, pixelFormat: .r32Float, planeIndex: 0)
        }
        var opacity = depthTexture == nil ? 0.0 : depthOpacity

        guard let drawable = layer.nextDrawable(), let commandBuffer = commandQueue.makeCommandBuffer() else { return }
        let renderPassDescriptor = MTLRenderPassDescriptor()
        renderPassDescriptor.colorAttachments[0].texture = drawable.texture
        renderPassDescriptor.colorAttachments[0].loadAction = .clear
        renderPassDescriptor.colorAttachments[0].clearColor = MTLClearColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 1.0)

        guard let renderEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: renderPassDescriptor) else { return }
        renderEncoder.label = "CameraAndDepthEncoder"
        renderEncoder.setCullMode(.none)
        renderEncoder.setRenderPipelineState(pipelineState)
        renderEncoder.setVertexBuffer(vertexBuffer, offset: 0, index: 0)
        renderEncoder.setFragmentTexture(CVMetalTextureGetTexture(textureY), index: 0)
        renderEncoder.setFragmentTexture(CVMetalTextureGetTexture(textureCbCr), index: 1)
        renderEncoder.setFragmentTexture(depthTexture.flatMap { CVMetalTextureGetTexture($0) } ?? emptyDepthTexture, index: 2)
        renderEncoder.setFragmentBytes(&opacity, length: MemoryLayout<Float>.size, index: 0)
        renderEncoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        renderEncoder.endEncoding()

        // The textures have to stay alive until the GPU is done with them.
        commandBuffer.addCompletedHandler { _ in
            withExtendedLifetime((textureY, textureCbCr, depthTexture)) {}
        }
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    private static func makePipelineState(device: MTLDevice, pixelFormat: MTLPixelFormat) -> MTLRenderPipelineState {
        let library = device.makeDefaultLibrary()!
        let pipeline = MTLRenderPipelineDescriptor()
        pipeline.label = "CameraAndDepthView"
        pipeline.vertexFunction = library.makeFunction(name: "drawRectangle")
        pipeline.fragmentFunction = library.makeFunction(name: "cameraAndDepthFragment")
        pipeline.colorAttachments[0].pixelFormat = pixelFormat
        return try! device.makeRenderPipelineState(descriptor: pipeline)
    }

    private func createTexture(fromPixelBuffer pixelBuffer: CVPixelBuffer, pixelFormat: MTLPixelFormat, planeIndex: Int) -> CVMetalTexture? {
        let width = CVPixelBufferGetWidthOfPlane(pixelBuffer, planeIndex)
        let height = CVPixelBufferGetHeightOfPlane(pixelBuffer, planeIndex)

        var texture: CVMetalTexture? = nil
        let status = CVMetalTextureCacheCreateTextureFromImage(nil, textureCache, pixelBuffer, nil, pixelFormat, width, height, planeIndex, &texture)
        return status == kCVReturnSuccess ? texture : nil
    }
}
