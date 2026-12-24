import Foundation
import VersaillesCore

/// Explicitly supported languages for Azure AI Speech Neural TTS in Lumière.
///
/// Portuguese is strictly locked to European Portuguese (`pt-PT`); `pt-BR` is never accepted
/// or substituted as a fallback.
public enum AzureNeuralLanguage: String, CaseIterable, Hashable, Codable, Sendable {
    /// European Portuguese (Portugal).
    case portuguesePortugal = "pt-PT"
    /// British English.
    case englishUK = "en-GB"
    /// American English.
    case englishUS = "en-US"
    /// European Spanish (Spain).
    case spanishSpain = "es-ES"
    /// French (France).
    case frenchFrance = "fr-FR"

    /// Human-readable label in Portuguese.
    public var displayName: String {
        switch self {
        case .portuguesePortugal: return "Português (Portugal)"
        case .englishUK: return "Inglês (Reino Unido)"
        case .englishUS: return "Inglês (EUA)"
        case .spanishSpain: return "Espanhol (Espanha)"
        case .frenchFrance: return "Francês (França)"
        }
    }

    /// Resolves a BCP-47 locale strictly within the supported catalog.
    /// Rejects `pt-BR` and unknown locales by returning `nil`.
    public static func resolve(_ raw: String) -> AzureNeuralLanguage? {
        let normalized = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "_", with: "-")
            .lowercased()
        switch normalized {
        case "pt-pt":
            return .portuguesePortugal
        case "en-gb":
            return .englishUK
        case "en-us", "en":
            return .englishUS
        case "es-es", "es":
            return .spanishSpain
        case "fr-fr", "fr":
            return .frenchFrance
        default:
            return nil
        }
    }
}

/// Curated Azure AI Speech Neural voices available on the permanent Free F0 tier
/// (500,000 neural characters/month) across PT-PT, English, Spanish, and French.
///
/// Never includes `pt-BR` voices and never silently substitutes another variant.
public enum AzureNeuralVoice: String, CaseIterable, Hashable, Codable, Sendable {
    // MARK: European Portuguese (pt-PT)
    case ptPTRaquel = "pt-PT-RaquelNeural"
    case ptPTDuarte = "pt-PT-DuarteNeural"
    case ptPTFernanda = "pt-PT-FernandaNeural"

    // MARK: English (en-GB / en-US)
    case enGBSonia = "en-GB-SoniaNeural"
    case enGBRyan = "en-GB-RyanNeural"
    case enUSAvaMultilingual = "en-US-AvaMultilingualNeural"
    case enUSAndrewMultilingual = "en-US-AndrewMultilingualNeural"
    case enUSAria = "en-US-AriaNeural"
    case enUSGuy = "en-US-GuyNeural"

    // MARK: Spanish (es-ES)
    case esESElvira = "es-ES-ElviraNeural"
    case esESAlvaro = "es-ES-AlvaroNeural"
    case esESAbril = "es-ES-AbrilNeural"

    // MARK: French (fr-FR)
    case frFRDenise = "fr-FR-DeniseNeural"
    case frFRHenri = "fr-FR-HenriNeural"
    case frFRVivienneMultilingual = "fr-FR-VivienneMultilingualNeural"
    case frFRRemyMultilingual = "fr-FR-RemyMultilingualNeural"

    /// Primary BCP-47 language of this voice.
    public var language: AzureNeuralLanguage {
        switch self {
        case .ptPTRaquel, .ptPTDuarte, .ptPTFernanda:
            return .portuguesePortugal
        case .enGBSonia, .enGBRyan:
            return .englishUK
        case .enUSAvaMultilingual, .enUSAndrewMultilingual, .enUSAria, .enUSGuy:
            return .englishUS
        case .esESElvira, .esESAlvaro, .esESAbril:
            return .spanishSpain
        case .frFRDenise, .frFRHenri, .frFRVivienneMultilingual, .frFRRemyMultilingual:
            return .frenchFrance
        }
    }

    /// Whether this voice is an Azure Multilingual Neural voice.
    public var isMultilingual: Bool {
        switch self {
        case .enUSAvaMultilingual, .enUSAndrewMultilingual,
             .frFRVivienneMultilingual, .frFRRemyMultilingual:
            return true
        default:
            return false
        }
    }

    /// Human-readable label shown in the Lumière voice selector.
    public var displayName: String {
        switch self {
        case .ptPTRaquel: return "Raquel (PT-PT Neural)"
        case .ptPTDuarte: return "Duarte (PT-PT Neural)"
        case .ptPTFernanda: return "Fernanda (PT-PT Neural)"
        case .enGBSonia: return "Sonia (EN-GB Neural)"
        case .enGBRyan: return "Ryan (EN-GB Neural)"
        case .enUSAvaMultilingual: return "Ava (EN-US Multilingual Neural)"
        case .enUSAndrewMultilingual: return "Andrew (EN-US Multilingual Neural)"
        case .enUSAria: return "Aria (EN-US Neural)"
        case .enUSGuy: return "Guy (EN-US Neural)"
        case .esESElvira: return "Elvira (ES-ES Neural)"
        case .esESAlvaro: return "Álvaro (ES-ES Neural)"
        case .esESAbril: return "Abril (ES-ES Neural)"
        case .frFRDenise: return "Denise (FR-FR Neural)"
        case .frFRHenri: return "Henri (FR-FR Neural)"
        case .frFRVivienneMultilingual: return "Vivienne (FR-FR Multilingual Neural)"
        case .frFRRemyMultilingual: return "Rémy (FR-FR Multilingual Neural)"
        }
    }

    /// All curated Azure neural voices belonging to `language`.
    public static func voices(for language: AzureNeuralLanguage) -> [AzureNeuralVoice] {
        allCases.filter { $0.language == language }
    }

    /// Recommended default voice for `language`.
    public static func defaultVoice(for language: AzureNeuralLanguage) -> AzureNeuralVoice {
        switch language {
        case .portuguesePortugal: return .ptPTRaquel
        case .englishUK: return .enGBSonia
        case .englishUS: return .enUSAvaMultilingual
        case .spanishSpain: return .esESElvira
        case .frenchFrance: return .frFRDenise
        }
    }

    /// Resolves a voice identifier strictly within the curated Azure neural catalog.
    /// Accepts either the full Azure short name (`pt-PT-RaquelNeural`, `en-GB-SoniaNeural`, etc.)
    /// or the unique short name (`raquel`, `duarte`, `sonia`, `ava`, `elvira`, `denise`, `vivienne`, etc.).
    /// Rejects any `pt-BR-*` or unapproved voice by returning `nil`.
    public static func resolve(_ raw: String?) -> AzureNeuralVoice? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let exact = AzureNeuralVoice(rawValue: trimmed) {
            return exact
        }
        let lower = trimmed.lowercased()
        if let caseInsensitive = allCases.first(where: { $0.rawValue.lowercased() == lower }) {
            return caseInsensitive
        }
        switch lower {
        case "raquel": return .ptPTRaquel
        case "duarte": return .ptPTDuarte
        case "fernanda": return .ptPTFernanda
        case "sonia": return .enGBSonia
        case "ryan": return .enGBRyan
        case "ava": return .enUSAvaMultilingual
        case "andrew": return .enUSAndrewMultilingual
        case "aria": return .enUSAria
        case "guy": return .enUSGuy
        case "elvira": return .esESElvira
        case "alvaro", "álvaro": return .esESAlvaro
        case "abril": return .esESAbril
        case "denise": return .frFRDenise
        case "henri": return .frFRHenri
        case "vivienne": return .frFRVivienneMultilingual
        case "remy", "rémy": return .frFRRemyMultilingual
        default:
            return nil
        }
    }
}

/// Official European Portuguese (`pt-PT`) neural voices available on Azure AI Speech
/// (kept as a focused PT-PT subset for backwards compatibility).
public enum AzurePortugalVoice: String, CaseIterable, Hashable, Codable, Sendable {
    /// Natural female European Portuguese neural voice (default recommendation).
    case raquel = "pt-PT-RaquelNeural"
    /// Natural male European Portuguese neural voice.
    case duarte = "pt-PT-DuarteNeural"
    /// Expressive female European Portuguese neural voice.
    case fernanda = "pt-PT-FernandaNeural"

    /// Corresponding entry in the expanded multilingual ``AzureNeuralVoice`` catalog.
    public var neuralVoice: AzureNeuralVoice {
        switch self {
        case .raquel: return .ptPTRaquel
        case .duarte: return .ptPTDuarte
        case .fernanda: return .ptPTFernanda
        }
    }

    /// Human-readable label shown in the Lumière voice selector.
    public var displayName: String { neuralVoice.displayName }

    /// Strict BCP-47 locale enforced in SSML `<speak xml:lang="...">`.
    public static let locale = AzureNeuralLanguage.portuguesePortugal.rawValue

    /// Resolves a voice identifier strictly within the European Portuguese neural catalog.
    /// Rejects any non-`pt-PT` voice (such as `pt-BR-*` or `en-US-*`) by returning `nil`.
    public static func resolve(_ raw: String?) -> AzurePortugalVoice? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let exact = AzurePortugalVoice(rawValue: trimmed) {
            return exact
        }
        switch trimmed.lowercased() {
        case "pt-pt-raquelneural", "raquel":
            return .raquel
        case "pt-pt-duarteneural", "duarte":
            return .duarte
        case "pt-pt-fernandaneural", "fernanda":
            return .fernanda
        default:
            return nil
        }
    }
}

/// Configuration for the opt-in Azure AI Speech Neural TTS provider (PT-PT, EN, ES, FR).
public struct AzureSpeechPortugalConfiguration: Sendable {
    /// Maximum characters accepted per single synthesis request.
    public static let maxInputCharacters = 4_000
    /// Raw PCM output format requested from Azure (matches `AudioFormat` 24 kHz mono PCM16).
    public static let outputFormat = "raw-24khz-16bit-mono-pcm"
    /// Sample rate in Hz for ``outputFormat``.
    public static let sampleRateHz = 24_000
    /// Default European Azure region close to Portugal.
    public static let defaultRegion = "westeurope"

    /// Azure Speech resource region (e.g. `"westeurope"`, `"swedencentral"`, `"northeurope"`).
    public var region: String
    /// Azure Speech subscription key (`Ocp-Apim-Subscription-Key`), kept in ``Secret``.
    public var apiKey: Secret?
    /// Selected Azure neural voice across supported languages (default: `pt-PT-RaquelNeural`).
    public var defaultNeuralVoice: AzureNeuralVoice
    /// Convenience PT-PT voice property (returns `.raquel` when `defaultNeuralVoice` is non-PT-PT).
    public var defaultVoice: AzurePortugalVoice {
        get { AzurePortugalVoice(rawValue: defaultNeuralVoice.rawValue) ?? .raquel }
        set { defaultNeuralVoice = newValue.neuralVoice }
    }
    /// Speaking rate multiplier clamped to `[0.65, 1.45]` (`1.0` = natural speed).
    public var speakingRate: Double
    /// Pitch adjustment in percent clamped to `[-15, 15]` (`0` = neutral).
    public var pitchPercent: Int
    /// User-Agent string sent to Azure Speech.
    public var userAgent: String

    public init(
        region: String = AzureSpeechPortugalConfiguration.defaultRegion,
        apiKey: Secret?,
        defaultVoice: AzurePortugalVoice = .raquel,
        speakingRate: Double = 1.0,
        pitchPercent: Int = 0,
        userAgent: String = "Lumiere-Windows/1.0"
    ) {
        self.init(
            region: region,
            apiKey: apiKey,
            defaultNeuralVoice: defaultVoice.neuralVoice,
            speakingRate: speakingRate,
            pitchPercent: pitchPercent,
            userAgent: userAgent
        )
    }

    public init(
        region: String = AzureSpeechPortugalConfiguration.defaultRegion,
        apiKey: Secret?,
        defaultNeuralVoice: AzureNeuralVoice,
        speakingRate: Double = 1.0,
        pitchPercent: Int = 0,
        userAgent: String = "Lumiere-Windows/1.0"
    ) {
        self.region = region.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.apiKey = apiKey
        self.defaultNeuralVoice = defaultNeuralVoice
        self.speakingRate = Self.clampedRate(speakingRate)
        self.pitchPercent = Self.clampedPitch(pitchPercent)
        self.userAgent = userAgent
    }

    /// Convenience initializer driven by a ``ProviderConfig`` (`options["region"]`, `options["voice"]`,
    /// `options["rate"]`, `options["pitch"]`).
    public init(config: ProviderConfig, apiKey: Secret?) {
        let region = config.options["region"] ?? Self.defaultRegion
        let voice = AzureNeuralVoice.resolve(config.options["voice"] ?? config.model) ?? .ptPTRaquel
        let rate = config.options["rate"].flatMap(Double.init) ?? 1.0
        let pitch = config.options["pitch"].flatMap(Int.init) ?? 0
        self.init(
            region: region,
            apiKey: apiKey,
            defaultNeuralVoice: voice,
            speakingRate: rate,
            pitchPercent: pitch
        )
    }

    /// Validates that `region` is a safe Azure region identifier (`[a-z0-9-]{2,32}`, no dots/slashes/spaces)
    /// to prevent SSRF or host injection.
    public static func isValidRegion(_ region: String) -> Bool {
        let trimmed = region.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard trimmed.count >= 2, trimmed.count <= 32 else { return false }
        guard let first = trimmed.first, let last = trimmed.last,
              first.isASCII, (first.isLetter || first.isNumber),
              last.isASCII, (last.isLetter || last.isNumber) else {
            return false
        }
        return trimmed.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 97 && scalar.value <= 122) || // a-z
            (scalar.value >= 48 && scalar.value <= 57) ||  // 0-9
            scalar.value == 45                             // -
        }
    }

    /// Official HTTPS synthesis endpoint for the validated Azure region.
    /// Returns `nil` when `region` fails strict host-safety validation.
    public var endpointURL: URL? {
        guard Self.isValidRegion(region) else { return nil }
        return URL(string: "https://\(region).tts.speech.microsoft.com/cognitiveservices/v1")
    }

    public static func clampedRate(_ rate: Double) -> Double {
        guard rate.isFinite else { return 1.0 }
        return min(max(rate, 0.65), 1.45)
    }

    public static func clampedPitch(_ pitch: Int) -> Int {
        min(max(pitch, -15), 15)
    }
}

/// XML-safe SSML builder for Azure AI Speech neural synthesis.
///
/// Escapes all XML metacharacters and strips control characters so arbitrary text
/// can never inject raw SSML tags or directives.
public enum AzureSpeechPortugalSSML {
    public static func escapeXML(_ text: String) -> String {
        var result = String()
        result.reserveCapacity(text.count + 16)
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": result.append("&amp;")
            case "<": result.append("&lt;")
            case ">": result.append("&gt;")
            case "\"": result.append("&quot;")
            case "'": result.append("&apos;")
            default:
                // Permit printable scalars plus tab/LF/CR; strip C0/C1 control characters.
                let v = scalar.value
                if v == 0x09 || v == 0x0A || v == 0x0D || (v >= 0x20 && v != 0x7F && !(v >= 0x80 && v <= 0x9F)) {
                    result.unicodeScalars.append(scalar)
                }
            }
        }
        return result
    }

    public static func formatRate(_ rate: Double) -> String {
        let clamped = AzureSpeechPortugalConfiguration.clampedRate(rate)
        let percent = Int(((clamped - 1.0) * 100.0).rounded())
        if percent == 0 { return "0%" }
        return percent > 0 ? "+\(percent)%" : "\(percent)%"
    }

    public static func formatPitch(_ pitchPercent: Int) -> String {
        let clamped = AzureSpeechPortugalConfiguration.clampedPitch(pitchPercent)
        if clamped == 0 { return "0%" }
        return clamped > 0 ? "+\(clamped)%" : "\(clamped)%"
    }

    /// Builds a strict SSML document for any curated ``AzureNeuralVoice``.
    public static func build(
        text: String,
        voice: AzureNeuralVoice,
        speakingRate: Double = 1.0,
        pitchPercent: Int = 0
    ) -> String {
        let escaped = escapeXML(text)
        let rateAttr = formatRate(speakingRate)
        let pitchAttr = formatPitch(pitchPercent)
        return """
        <speak version="1.0" xmlns="http://www.w3.org/2001/10/synthesis" xml:lang="\(voice.language.rawValue)">\
        <voice name="\(voice.rawValue)">\
        <prosody rate="\(rateAttr)" pitch="\(pitchAttr)">\(escaped)</prosody>\
        </voice>\
        </speak>
        """
    }

    /// Backwards-compatible overload for ``AzurePortugalVoice``.
    public static func build(
        text: String,
        voice: AzurePortugalVoice,
        speakingRate: Double = 1.0,
        pitchPercent: Int = 0
    ) -> String {
        build(text: text, voice: voice.neuralVoice, speakingRate: speakingRate, pitchPercent: pitchPercent)
    }
}

/// Opt-in streaming neural text-to-speech provider backed by Microsoft Azure AI Speech
/// (compatible with the permanent Free F0 tier: 500,000 neural characters/month).
///
/// - Supports European Portuguese (`pt-PT`), English (`en-GB`, `en-US`), Spanish (`es-ES`),
///   and French (`fr-FR`) curated neural voices.
/// - Strictly refuses `pt-BR` and mismatched voice/locale pairs with zero silent fallback.
/// - Streams raw `raw-24khz-16bit-mono-pcm` directly to ``AudioChunk`` with odd-byte alignment.
/// - Never logs or leaks the subscription key in errors.
public final class AzureSpeechPortugalTTSProvider: TextToSpeechProvider, @unchecked Sendable {
    public let id: ProviderID
    public let kind = ProviderKind.textToSpeech
    public let displayName: String
    public let capabilities: Set<Capability> = [.textToSpeech, .streamingOutput]

    private let configuration: AzureSpeechPortugalConfiguration
    private let transport: any HTTPTransport

    public init(
        id: ProviderID = ProviderID(rawValue: "azure-speech-neural"),
        displayName: String = "Azure AI Speech Neural (PT-PT / EN / ES / FR)",
        configuration: AzureSpeechPortugalConfiguration,
        transport: any HTTPTransport
    ) {
        self.id = id
        self.displayName = displayName
        self.configuration = configuration
        self.transport = transport
    }

    public convenience init(config: ProviderConfig, apiKey: Secret?, transport: any HTTPTransport) {
        self.init(
            id: config.id,
            displayName: "Azure AI Speech Neural (PT-PT / EN / ES / FR)",
            configuration: AzureSpeechPortugalConfiguration(config: config, apiKey: apiKey),
            transport: transport
        )
    }

    /// Validates that a caller-supplied locale belongs to the supported catalog (`pt-PT`, `en-GB`,
    /// `en-US`, `es-ES`, `fr-FR`) or is empty. `pt-BR` and unsupported locales are explicitly refused.
    public static func isAcceptableLocale(_ locale: String) -> Bool {
        let trimmed = locale.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return true }
        return AzureNeuralLanguage.resolve(trimmed) != nil
    }

    /// Maps Azure Speech HTTP status codes into safe, actionable PT-PT errors without leaking secrets.
    public static func mapHTTPError(status: Int) -> VersaillesError {
        switch status {
        case 401, 403:
            return .providerUnavailable(
                "Chave ou região Azure Speech inválida (HTTP \(status)). Verifica a chave e a região do recurso Speech; nenhum fallback alternativo foi usado."
            )
        case 429:
            return .providerUnavailable(
                "Limite de utilização do Azure Speech atingido (HTTP 429, ex. quota mensal do plano gratuito F0). A resposta escrita foi mantida."
            )
        case 400:
            return .invalidInput(
                "Pedido SSML rejeitado pelo Azure Speech (HTTP 400). Verifica a voz neural seleccionada."
            )
        default:
            return .providerUnavailable(
                "Serviço Azure Speech temporariamente indisponível (HTTP \(status)). A resposta escrita foi mantida sem recurso a outra variante."
            )
        }
    }

    public func synthesize(_ text: String, voice: String?, locale: String) -> AsyncThrowingStream<AudioChunk, Error> {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let configuration = self.configuration
        let transport = self.transport

        return AsyncThrowingStream<AudioChunk, Error> { continuation in
            guard !trimmed.isEmpty else {
                continuation.finish()
                return
            }
            guard trimmed.count <= AzureSpeechPortugalConfiguration.maxInputCharacters else {
                continuation.finish(throwing: VersaillesError.invalidInput(
                    "Texto demasiado longo para síntese Azure Speech (máximo \(AzureSpeechPortugalConfiguration.maxInputCharacters) caracteres)."
                ))
                return
            }

            let trimmedLocale = locale.trimmingCharacters(in: .whitespacesAndNewlines)
            let requestedLanguage: AzureNeuralLanguage?
            if trimmedLocale.isEmpty {
                requestedLanguage = nil
            } else {
                guard let resolvedLang = AzureNeuralLanguage.resolve(trimmedLocale) else {
                    continuation.finish(throwing: VersaillesError.invalidInput(
                        "Idioma '\(locale)' não suportado no Azure AI Speech do Lumière (suportados: pt-PT, en-GB, en-US, es-ES, fr-FR; nunca recorre a pt-BR)."
                    ))
                    return
                }
                requestedLanguage = resolvedLang
            }

            let resolvedVoice: AzureNeuralVoice
            if let requestedVoice = voice?.trimmingCharacters(in: .whitespacesAndNewlines), !requestedVoice.isEmpty {
                guard let matched = AzureNeuralVoice.resolve(requestedVoice) else {
                    continuation.finish(throwing: VersaillesError.invalidInput(
                        "Voz '\(requestedVoice)' não pertence ao catálogo neural Azure suportado (PT-PT, EN-GB, EN-US, ES-ES, FR-FR). Nenhum fallback foi usado."
                    ))
                    return
                }
                if let requestedLanguage, matched.language != requestedLanguage {
                    continuation.finish(throwing: VersaillesError.invalidInput(
                        "A voz '\(matched.rawValue)' (\(matched.language.rawValue)) não corresponde ao idioma pedido '\(requestedLanguage.rawValue)'. Nenhum fallback foi usado."
                    ))
                    return
                }
                resolvedVoice = matched
            } else if let requestedLanguage {
                if configuration.defaultNeuralVoice.language == requestedLanguage {
                    resolvedVoice = configuration.defaultNeuralVoice
                } else {
                    resolvedVoice = AzureNeuralVoice.defaultVoice(for: requestedLanguage)
                }
            } else {
                resolvedVoice = configuration.defaultNeuralVoice
            }

            guard let endpoint = configuration.endpointURL else {
                continuation.finish(throwing: VersaillesError.invalidInput(
                    "Região Azure Speech inválida ('\(configuration.region)'). Usa uma região oficial como 'westeurope'."
                ))
                return
            }

            guard let apiKey = configuration.apiKey?.reveal().trimmingCharacters(in: .whitespacesAndNewlines),
                  !apiKey.isEmpty else {
                continuation.finish(throwing: VersaillesError.providerUnavailable(
                    "Falta a chave de API do Azure AI Speech. Configura a chave do plano F0 ou muda para voz local PT-PT."
                ))
                return
            }

            let ssml = AzureSpeechPortugalSSML.build(
                text: trimmed,
                voice: resolvedVoice,
                speakingRate: configuration.speakingRate,
                pitchPercent: configuration.pitchPercent
            )
            let body = Data(ssml.utf8)

            let headers: [String: String] = [
                "Ocp-Apim-Subscription-Key": apiKey,
                "Content-Type": "application/ssml+xml",
                "X-Microsoft-OutputFormat": AzureSpeechPortugalConfiguration.outputFormat,
                "User-Agent": configuration.userAgent,
            ]
            let request = HTTPRequest(
                url: endpoint,
                method: "POST",
                headers: headers,
                body: body
            )

            let task = Task {
                do {
                    let sampleRate = Double(AzureSpeechPortugalConfiguration.sampleRateHz)
                    let chunkFormat = AudioFormat(sampleRate: sampleRate, channelCount: 1, encoding: .pcmInt16)
                    var leftover: UInt8?
                    var samplesEmitted: UInt64 = 0

                    func emit(_ data: Data) {
                        guard !data.isEmpty else { return }
                        let hostTime = UInt64((Double(samplesEmitted) / sampleRate) * 1_000_000_000)
                        samplesEmitted += UInt64(data.count / 2)
                        continuation.yield(AudioChunk(format: chunkFormat, data: data, hostTimeNanos: hostTime))
                    }

                    try Task.checkCancellation()
                    for try await data in transport.stream(request) {
                        try Task.checkCancellation()
                        guard !data.isEmpty else { continue }
                        var merged = Data()
                        if let pending = leftover { merged.append(pending) }
                        merged.append(data)
                        if merged.count % 2 == 1 {
                            leftover = merged.last
                            merged = merged.dropLast()
                        } else {
                            leftover = nil
                        }
                        emit(merged)
                    }
                    try Task.checkCancellation()
                    // A normal HTTP EOF is not proof that a complete PCM utterance was received.
                    guard samplesEmitted > 0, leftover == nil else {
                        throw VersaillesError.providerUnavailable("A resposta de voz chegou vazia ou incompleta.")
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: CancellationError())
                } catch let error as VersaillesError {
                    if case let .http(status, _) = error {
                        continuation.finish(throwing: Self.mapHTTPError(status: status))
                    } else {
                        continuation.finish(throwing: error)
                    }
                } catch {
                    if Task.isCancelled {
                        continuation.finish(throwing: VersaillesError.cancelled)
                    } else {
                        continuation.finish(throwing: VersaillesError.network("Falhou a ligação ao serviço de voz."))
                    }
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
