// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import ApplicationServices
import AVFoundation
import Speech
import SwiftUI

struct DictationSettingsCard: View {
    var body: some View {
        if #available(macOS 26.0, *) { DictationSettingsContent() }
    }
}

@available(macOS 26.0, *)
private struct DictationSettingsContent: View {
    @ObservedObject private var service = DictationService.shared
    @AppStorage(DefaultsKey.dictationEnabled) private var enabled = false
    @AppStorage(DefaultsKey.dictationShortcut) private var shortcut = ""
    @AppStorage(DefaultsKey.dictationLocale) private var locale = "pt_BR"
    @AppStorage(DefaultsKey.dictationMicrophone) private var microphone = ""
    @AppStorage(DefaultsKey.dictationWords) private var words = ""
    @AppStorage(DefaultsKey.dictationRemoveFillers) private var removeFillers = true
    @AppStorage(DefaultsKey.dictationPolish) private var polish = false
    @AppStorage(DefaultsKey.dictationTrailingSpace) private var trailingSpace = false
    @AppStorage(DefaultsKey.dictationFinalPeriod) private var finalPeriod = false
    @AppStorage(DefaultsKey.dictationJoinPauses) private var joinPauses = true
    @AppStorage(DefaultsKey.dictationSilenceTimeout) private var silenceTimeout = 30
    @AppStorage(DefaultsKey.dictationSubmit) private var submit = false
    @AppStorage(DefaultsKey.dictationSounds) private var sounds = true
    @AppStorage(DefaultsKey.dictationMute) private var mute = false
    @AppStorage(DefaultsKey.dictationHistory) private var keepsHistory = true
    @State private var locales: [String] = []
    @State private var installed = true
    @State private var download: Progress?
    @State private var downloadError = false
    @State private var history: [String] = []

    var body: some View {
        SettingsCard {
            Text(ForkText.pick("Ditado", "Dictation")).font(.headline)
            Toggle(ForkText.pick("Ditar em qualquer app", "Dictate into any app"), isOn: $enabled)
                .onChange(of: enabled) { _, _ in service.sync() }
            Text(ForkText.pick("Segure o atalho e fale, ou toque uma vez para começar e outra para terminar. A voz é transcrita no próprio Mac.",
                               "Hold the shortcut and speak, or tap once to start and again to finish. Speech is transcribed on this Mac."))
                .font(.caption).foregroundStyle(.secondary)
            Text(ForkText.pick("Aperte o atalho duas vezes seguidas para colar o último ditado.",
                               "Press the shortcut twice in a row to paste the last dictation."))
                .font(.caption).foregroundStyle(.secondary)
            if enabled { options }
        }
        .task {
            locales = await SpeechTranscriber.supportedLocales.map(\.identifier).sorted()
            history = DictationHistory.all()
        }
        .task(id: locale) {
            downloadError = false
            let available = await DictationTranscription.isInstalled(Locale(identifier: locale))
            guard !Task.isCancelled else { return }
            installed = available
        }
        .onChange(of: service.phase) { _, phase in
            if phase == .idle { history = DictationHistory.all() }
        }
    }

    @ViewBuilder private var options: some View {
        if !service.recoveryText.isEmpty {
            Text(ForkText.pick("Texto recuperável", "Recoverable text")).font(.headline)
            Text(service.recoveryText).textSelection(.enabled)
            Button(ForkText.pick("Copiar texto recuperável", "Copy recoverable text")) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(service.recoveryText, forType: .string)
            }
        }
        if service.historyError {
            Text(ForkText.pick("Não foi possível salvar o histórico.", "Could not save history."))
                .foregroundStyle(.red)
        }
        if AVCaptureDevice.authorizationStatus(for: .audio) == .denied || AVCaptureDevice.authorizationStatus(for: .audio) == .restricted {
            Button(ForkText.pick("Abrir ajustes do microfone", "Open Microphone Settings")) {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") { NSWorkspace.shared.open(url) }
            }
        }
        if !AXIsProcessTrusted() {
            Button(ForkText.pick("Abrir ajustes de Acessibilidade", "Open Accessibility Settings")) {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") { NSWorkspace.shared.open(url) }
            }
        }
        HStack {
            Text(ForkText.pick("Atalho", "Shortcut"))
            Spacer()
            ShortcutRecorderButton(
                shortcut: GlobalShortcut(storageValue: shortcut) ?? DictationService.defaultShortcut,
                isEnabled: true, waitingTitle: ForkText.pick("Pressione…", "Press…"),
                invalidAction: {}, captureAction: { shortcut = $0.storageValue; service.sync() })
                .frame(width: 140)
        }
        if service.shortcutRefused {
            Text(ForkText.pick("Esse atalho já está em uso.", "That shortcut is taken."))
                .font(.caption).foregroundStyle(.orange)
        }
        Picker(ForkText.pick("Idioma", "Language"), selection: $locale) {
            ForEach(locales.isEmpty ? [locale] : locales, id: \.self) {
                Text(Locale.current.localizedString(forIdentifier: $0) ?? $0).tag($0)
            }
        }
        .disabled(download != nil)
        if !installed {
            HStack {
                if let download {
                    ProgressView(download)
                } else {
                    Button(ForkText.pick("Baixar modelo do idioma", "Download language model")) { fetchModel() }
                }
            }
            if downloadError {
                Text(ForkText.pick("O download falhou.", "The download failed.")).font(.caption).foregroundStyle(.red)
            }
        }
        Picker(ForkText.pick("Microfone", "Microphone"), selection: $microphone) {
            Text(ForkText.pick("Padrão do sistema", "System default")).tag("")
            ForEach(AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio,
                                                     position: .unspecified).devices, id: \.uniqueID) {
                Text($0.localizedName).tag($0.uniqueID)
            }
        }
        Toggle(ForkText.pick("Remover hesitações (hum, hã)", "Remove filler sounds"), isOn: $removeFillers)
        Toggle(ForkText.pick("Revisar pontuação com Apple Intelligence", "Fix punctuation with Apple Intelligence"), isOn: $polish)
        Toggle(ForkText.pick("Espaço depois do texto", "Add a trailing space"), isOn: $trailingSpace)
        Toggle(ForkText.pick("Ponto final no fim do texto", "End the text with a full stop"), isOn: $finalPeriod)
        Toggle(ForkText.pick("Não encerrar a frase nas pausas", "Do not end sentences at pauses"), isOn: $joinPauses)
        Picker(ForkText.pick("Encerrar após silêncio de", "Stop after silence of"), selection: $silenceTimeout) {
            ForEach([10, 30, 60, 120], id: \.self) { Text("\($0) s").tag($0) }
            Text(ForkText.pick("Nunca", "Never")).tag(0)
        }
        Toggle(ForkText.pick("Pressionar Return depois de colar", "Press Return after pasting"), isOn: $submit)
        Toggle(ForkText.pick("Sons de início e fim", "Start and stop sounds"), isOn: $sounds)
        Toggle(ForkText.pick("Silenciar o Mac enquanto grava", "Mute the Mac while recording"), isOn: $mute)
        Text(ForkText.pick("Palavras personalizadas, uma por linha: ouvido=escrito",
                           "Custom words, one per line: heard=written"))
        TextEditor(text: $words).font(.body.monospaced()).frame(height: 70)
        Toggle(ForkText.pick("Guardar histórico", "Keep history"), isOn: $keepsHistory)
        DisclosureGroup(ForkText.pick("Últimos ditados", "Recent dictations")) {
            ForEach(Array(history.prefix(10).enumerated()), id: \.offset) { _, entry in
                HStack {
                    Text(entry).lineLimit(2).textSelection(.enabled)
                    Spacer()
                    Button(ForkText.pick("Copiar", "Copy")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(entry, forType: .string)
                    }
                }
            }
            Button(ForkText.pick("Apagar histórico", "Clear history")) { DictationHistory.clear(); history = [] }
        }
        .onAppear { history = DictationHistory.all() }
    }

    private func fetchModel() {
        downloadError = false
        download = Progress(totalUnitCount: 1)
        let wanted = locale
        Task {
            do {
                try await DictationTranscription.installModel(for: Locale(identifier: wanted)) { progress in
                    download = progress
                }
            } catch { downloadError = true }
            installed = await DictationTranscription.isInstalled(Locale(identifier: wanted))
            download = nil
        }
    }
}
