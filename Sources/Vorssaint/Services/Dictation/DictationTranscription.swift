// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AVFoundation
import Speech

/// Fork addition: one utterance through Apple's on-device SpeechAnalyzer.
@available(macOS 26.0, *)
final class DictationTranscription: @unchecked Sendable {
    enum Failure: Error { case unsupportedLocale, noAudioFormat, microphoneUnavailable }

    private let analyzer: SpeechAnalyzer
    private let format: AVAudioFormat
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private let results: Task<String, Error>
    /// Only ever touched by the thread delivering audio.
    private var converter: AVAudioConverter?

    static func transcriber(for locale: Locale) async throws -> SpeechTranscriber {
        guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale)
        else { throw Failure.unsupportedLocale }
        return SpeechTranscriber(locale: supported, transcriptionOptions: [],
                                 reportingOptions: [.volatileResults, .fastResults],
                                 attributeOptions: [])
    }

    /// Fetches the system's model for this language when it is not here yet.
    static func installModel(for locale: Locale,
                             progress: @escaping @MainActor @Sendable (Progress) -> Void) async throws {
        let module = try await transcriber(for: locale)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            await progress(request.progress)
            try await request.downloadAndInstall()
        }
    }

    static func isInstalled(_ locale: Locale) async -> Bool {
        guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else { return false }
        let wanted = supported.identifier(.bcp47)
        return await SpeechTranscriber.installedLocales.contains { $0.identifier(.bcp47) == wanted }
    }

    init(locale: Locale, words: [String], joiningPauses: Bool,
         onText: @escaping @Sendable (String) -> Void) async throws {
        let transcriber = try await Self.transcriber(for: locale)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber])
        else { throw Failure.noAudioFormat }
        self.format = format
        analyzer = SpeechAnalyzer(modules: [transcriber])
        if !words.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings[.general] = words
            try await analyzer.setContext(context)
        }
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        input = continuation
        results = Task {
            // A final result replaces the volatile guesses for its stretch of
            // audio, so only finals are kept.
            var settled = ""
            for try await result in transcriber.results {
                let piece = String(result.text.characters)
                let whole = joiningPauses ? DictationText.join(settled, piece) : settled + piece
                if result.isFinal { settled = whole }
                onText(whole)
            }
            return settled
        }
        do {
            try await analyzer.start(inputSequence: stream)
        } catch {
            await cancel()
            throw error
        }
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        if buffer.format == format {
            // The tap reuses its buffer, so the analyzer needs its own copy.
            if let copy = buffer.copy() as? AVAudioPCMBuffer { input.yield(AnalyzerInput(buffer: copy)) }
            return
        }
        if converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: format)
            converter?.primeMethod = .none
        }
        let capacity = AVAudioFrameCount(
            (Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate).rounded(.up)) + 16
        guard let converter,
              let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
        var supplied = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            status.pointee = supplied ? .noDataNow : .haveData
            defer { supplied = true }
            return supplied ? nil : buffer
        }
        if error == nil, output.frameLength > 0 { input.yield(AnalyzerInput(buffer: output)) }
    }

    func finish() async throws -> String {
        // Finalizing never returns when no audio was sent at all, which a key
        // released right at the start can cause; a moment of silence avoids it.
        if let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1600) {
            silence.frameLength = 1600
            for channel in UnsafeMutableAudioBufferListPointer(silence.mutableAudioBufferList) {
                if let data = channel.mData { memset(data, 0, Int(channel.mDataByteSize)) }
            }
            input.yield(AnalyzerInput(buffer: silence))
        }
        input.finish()
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        return try await results.value
    }

    func cancel() async {
        input.finish()
        results.cancel()
        await analyzer.cancelAndFinishNow()
    }
}
