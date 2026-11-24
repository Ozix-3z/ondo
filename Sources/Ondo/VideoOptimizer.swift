import AVFoundation

/// Vídeo maior que a tela ou com mais quadros por segundo que o escolhido nas Preferências ganha, uma vez, uma
/// cópia no tamanho que cobre a tela e no fps escolhido. Decodificar custa pixels × quadros: um 4K 60 fps numa
/// tela 1080p a 30 fps cai para ~1/8 do trabalho. Sem áudio (o Ondo toca sempre mudo).
enum VideoOptimizer {
    static let folder = MediaCache.folder("optimized")

    struct Target: Sendable, Equatable {
        let size: CGSize
        let fps: Double // fps da cópia
        var fpsLabel: String { fps == fps.rounded() ? "\(Int(fps)) fps" : String(format: "%.2f fps", fps) } // i18n-ignore (log)
    }

    static func cacheURL(for source: URL, target: Target) -> URL {
        folder.appendingPathComponent(MediaCache.name(for: source, "\(Int(target.size.width))x\(Int(target.size.height))@\(target.fps)"))
    }

    /// Tamanho e fps da cópia, ou nil se o vídeo já cabe na tela e no fps (tocar o original é o mais leve).
    static func target(for url: URL, settings: LighterCopySettings) async -> Target? {
        guard let info = try? await info(url) else { return nil }
        let (size, fps) = info
        ondoLog("vídeo %@: %dx%d %.0f fps", url.lastPathComponent, Int(size.width), Int(size.height), fps)

        // Cobre a maior tela (o modo Preencher corta o que sobra): nunca aumenta.
        var scale = 1.0
        if settings.limitVideoToScreen, settings.screenPixels.width > 0, settings.screenPixels.height > 0 {
            scale = min(1, max(settings.screenPixels.width / size.width, settings.screenPixels.height / size.height))
        }
        let width = max(2, Int((size.width * scale).rounded()) & ~1)
        let height = max(2, Int((size.height * scale).rounded()) & ~1)
        let smaller = Double(width) < size.width - 2 || Double(height) < size.height - 2
        let wantedFPS = settings.videoFPS.map { min($0, fps) } ?? fps
        let slower = fps > 0 && wantedFPS < fps - 1 // tolerância: 30 e 29,97 são o mesmo
        guard smaller || slower else { return nil }
        return Target(size: CGSize(width: width, height: height), fps: slower ? wantedFPS : fps)
    }

    /// Tamanho já girado (vídeo gravado em pé) e fps nominal.
    private static func info(_ url: URL) async throws -> (CGSize, Double) {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw LoadError.invalid }
        let (natural, transform, fps) = try await track.load(.naturalSize, .preferredTransform, .nominalFrameRate)
        let r = CGRect(origin: .zero, size: natural).applying(transform)
        return (CGSize(width: abs(r.width), height: abs(r.height)), Double(fps))
    }

    /// Gera a cópia em `dest` (via `.partial.mov`). Cancelável.
    static func optimize(_ source: URL, target: Target, to dest: URL) async throws {
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw LoadError.invalid }
        let (natural, transform, timeRange) = try await track.load(.naturalSize, .preferredTransform, .timeRange)

        // Só a trilha de vídeo.
        let composition = AVMutableComposition()
        guard let videoTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw LoadError.invalid }
        try videoTrack.insertTimeRange(timeRange, of: track, at: .zero)

        // Gira como o original e escala para o tamanho da cópia.
        let oriented = CGRect(origin: .zero, size: natural).applying(transform)
        let scale = CGAffineTransform(scaleX: target.size.width / abs(oriented.width), y: target.size.height / abs(oriented.height))
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTrack)
        layer.setTransform(transform.concatenating(CGAffineTransform(translationX: -oriented.minX, y: -oriented.minY))
            .concatenating(scale), at: .zero)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: composition.duration)
        instruction.layerInstructions = [layer]
        let video = AVMutableVideoComposition()
        video.renderSize = target.size
        video.frameDuration = CMTime(seconds: 1 / target.fps, preferredTimescale: 60_000)
        video.instructions = [instruction]

        let presets = AVAssetExportSession.exportPresets(compatibleWith: composition)
        let preset = presets.contains(AVAssetExportPresetHEVCHighestQuality) ? AVAssetExportPresetHEVCHighestQuality
            : AVAssetExportPresetHighestQuality // Mac sem encoder HEVC: H.264
        guard let session = AVAssetExportSession(asset: composition, presetName: preset) else { throw LoadError.invalid }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let partial = MediaCache.partial(for: dest)
        try? FileManager.default.removeItem(at: partial)
        session.videoComposition = video
        session.outputURL = partial
        session.outputFileType = .mov

        await withTaskCancellationHandler {
            await session.export()
        } onCancel: {
            session.cancelExport()
        }
        do {
            try Task.checkCancellation()
            guard session.status == .completed else { throw session.error ?? LoadError.invalid }
            try MediaCache.finish(partial, as: dest)
        } catch {
            try? FileManager.default.removeItem(at: partial)
            throw error
        }
    }
}
