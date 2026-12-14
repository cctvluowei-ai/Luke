import AppKit
import OpenGL
import OpenGL.GL3
import QuartzCore

private let requestVideoDraw: @convention(c) (UnsafeMutableRawPointer?) -> Void = { target in
    guard let target else { return }
    let layer = Unmanaged<VideoLayer>.fromOpaque(target).takeUnretainedValue()
    DispatchQueue.main.async { [weak layer] in
        layer?.setNeedsDisplay()
    }
}

final class VideoLayer: CAOpenGLLayer {
    private let format: CGLPixelFormatObj
    private let context: CGLContextObj
    private var player: OpaquePointer?

    static func make() -> VideoLayer? {
        var chosen: CGLPixelFormatObj?
        var count: GLint = 0
        let attributes: [CGLPixelFormatAttribute] = [
            kCGLPFAOpenGLProfile, CGLPixelFormatAttribute(kCGLOGLPVersion_3_2_Core.rawValue),
            kCGLPFAAccelerated, kCGLPFAAllowOfflineRenderers, kCGLPFAColorSize,
            CGLPixelFormatAttribute(24), CGLPixelFormatAttribute(0)
        ]
        CGLChoosePixelFormat(attributes, &chosen, &count)
        guard let chosen else { return nil }
        var created: CGLContextObj?
        CGLCreateContext(chosen, nil, &created)
        guard let created else {
            CGLReleasePixelFormat(chosen)
            return nil
        }
        return VideoLayer(format: chosen, context: created)
    }

    private init(format: CGLPixelFormatObj, context: CGLContextObj) {
        self.format = format
        self.context = context
        super.init()
        isAsynchronous = false
        isOpaque = true
        needsDisplayOnBoundsChange = true
        backgroundColor = NSColor.black.cgColor
        colorspace = CGColorSpace(name: CGColorSpace.sRGB)
    }

    override init(layer: Any) {
        let original = layer as! VideoLayer
        format = CGLRetainPixelFormat(original.format)
        context = CGLRetainContext(original.context)
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        detach()
        CGLReleaseContext(context)
        CGLReleasePixelFormat(format)
    }

    override func copyCGLPixelFormat(forDisplayMask mask: UInt32) -> CGLPixelFormatObj {
        CGLRetainPixelFormat(format)
    }

    override func copyCGLContext(forPixelFormat pf: CGLPixelFormatObj) -> CGLContextObj {
        CGLRetainContext(context)
    }

    private func withContext<T>(_ action: () -> T) -> T {
        CGLLockContext(context)
        let previous = CGLGetCurrentContext()
        CGLSetCurrentContext(context)
        defer {
            CGLSetCurrentContext(previous)
            CGLUnlockContext(context)
        }
        return action()
    }

    func attach(_ engine: OpaquePointer) -> Bool {
        withContext {
            guard lp_prepare_video(engine, requestVideoDraw, Unmanaged.passUnretained(self).toOpaque()) >= 0 else {
                return false
            }
            player = engine
            return true
        }
    }

    func detach() {
        withContext {
            guard let player else { return }
            lp_destroy_video(player)
            self.player = nil
        }
    }

    override func draw(inCGLContext ctx: CGLContextObj, pixelFormat pf: CGLPixelFormatObj,
                       forLayerTime time: CFTimeInterval, displayTime: UnsafePointer<CVTimeStamp>?) {
        withContext {
            var viewport: [GLint] = [0, 0, 0, 0]
            var framebuffer: GLint = 0
            glGetIntegerv(GLenum(GL_VIEWPORT), &viewport)
            glGetIntegerv(GLenum(GL_DRAW_FRAMEBUFFER_BINDING), &framebuffer)
            if let player {
                lp_render(player, framebuffer, viewport[2], viewport[3])
            } else {
                glClearColor(0, 0, 0, 1)
                glClear(GLbitfield(GL_COLOR_BUFFER_BIT))
            }
            super.draw(inCGLContext: ctx, pixelFormat: pf, forLayerTime: time, displayTime: displayTime)
        }
    }
}
