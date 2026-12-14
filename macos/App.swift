import AppKit
import UniformTypeIdentifiers

private let canvas = NSColor(calibratedRed: 0.055, green: 0.065, blue: 0.09, alpha: 1)
private let surfaceColor = NSColor(calibratedRed: 0.105, green: 0.12, blue: 0.16, alpha: 1)
private let quiet = NSColor(calibratedRed: 0.65, green: 0.69, blue: 0.77, alpha: 1)
private let purple = NSColor(calibratedRed: 0.73, green: 0.65, blue: 1, alpha: 1)
private let teal = NSColor(calibratedRed: 0.33, green: 0.85, blue: 0.75, alpha: 1)

private func text(_ string: String, size: CGFloat = 14, weight: NSFont.Weight = .regular, color: NSColor = .labelColor) -> NSTextField {
    let label = NSTextField(labelWithString: string); label.font = .systemFont(ofSize: size, weight: weight); label.textColor = color
    label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return label
}
private func stack(_ views: [NSView], vertical: Bool = true, space: CGFloat = 10) -> NSStackView {
    let result = NSStackView(views: views); result.orientation = vertical ? .vertical : .horizontal
    result.alignment = vertical ? .leading : .centerY; result.spacing = space
    return result
}
private func button(_ title: String, target: AnyObject, action: Selector) -> NSButton {
    let result = NSButton(title: title, target: target, action: action); result.bezelStyle = .rounded; result.controlSize = .large
    return result
}
private func clock(_ seconds: Double) -> String {
    let millis = Int64(max(0, seconds) * 1000)
    return String(format: "%lld:%02lld.%03lld", millis / 60000, (millis / 1000) % 60, millis % 1000)
}

final class WaveformView: NSView {
    var values: [Float] = [] { didSet { needsDisplay = true } }
    var color = purple
    var position: Double = 0 { didSet { needsDisplay = true } }
    var concealed = false { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        let center = bounds.height / 2
        let baseline = NSBezierPath(); baseline.move(to: NSPoint(x: 0, y: center)); baseline.line(to: NSPoint(x: bounds.width, y: center))
        color.withAlphaComponent(0.25).setStroke(); baseline.stroke()
        if !concealed, !values.isEmpty {
            let path = NSBezierPath(); path.lineWidth = 1
            let maximum = max(Float(0.001), values.max() ?? 1)
            for (index, peak) in values.enumerated() {
                let x = CGFloat(index) / CGFloat(max(1, values.count - 1)) * bounds.width
                let height = CGFloat(peak / maximum) * (center - 2)
                path.move(to: NSPoint(x: x, y: center - height)); path.line(to: NSPoint(x: x, y: center + height))
            }
            color.withAlphaComponent(0.8).setStroke(); path.stroke()
        }
        if !values.isEmpty {
            NSColor.white.withAlphaComponent(0.75).setStroke()
            let playhead = NSBezierPath(); let x = CGFloat(max(0, min(1, position))) * bounds.width
            playhead.move(to: NSPoint(x: x, y: 0)); playhead.line(to: NSPoint(x: x, y: bounds.height)); playhead.stroke()
        }
    }
}

final class TrackCard: NSView {
    let slot: Int
    let filename = text("Drop a WAV or MP3 here", size: 18, weight: .semibold)
    let metadata = text("Choose a mix to prepare for playback.", color: quiet)
    let metrics = text("Loudness will be measured before playback.", size: 13, color: quiet)
    let waveform = WaveformView()
    let progress = NSProgressIndicator()
    var onFiles: (([URL], Int) -> Void)?
    var highlighted = false { didSet { needsDisplay = true } }
    let chooser = NSButton()
    init(slot: Int) {
        self.slot = slot
        super.init(frame: .zero)
        registerForDraggedTypes([.fileURL])
        setAccessibilityElement(true); setAccessibilityRole(.group); setAccessibilityLabel("Mix \(slot == 0 ? "A" : "B") audio drop area")
        let title = text("MIX \(slot == 0 ? "A" : "B")", size: 14, weight: .bold, color: slot == 0 ? purple : teal)
        waveform.color = slot == 0 ? purple : teal
        filename.maximumNumberOfLines = 1; filename.lineBreakMode = .byTruncatingMiddle
        metadata.maximumNumberOfLines = 1; metadata.lineBreakMode = .byTruncatingTail
        metrics.maximumNumberOfLines = 1; metrics.lineBreakMode = .byTruncatingTail
        waveform.heightAnchor.constraint(equalToConstant: 42).isActive = true
        progress.isIndeterminate = false; progress.minValue = 0; progress.maxValue = 1; progress.style = .bar
        progress.heightAnchor.constraint(equalToConstant: 8).isActive = true
        chooser.title = "Choose mix \(slot == 0 ? "A" : "B")…"; chooser.target = self; chooser.action = #selector(choose)
        chooser.bezelStyle = .rounded; chooser.controlSize = .large
        let content = stack([title, filename, metadata, metrics, waveform, progress, chooser], space: 9)
        addSubview(content); content.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20), content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            content.topAnchor.constraint(equalTo: topAnchor, constant: 18), content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -18),
            heightAnchor.constraint(equalToConstant: 264)
        ])
        for view in [filename, metadata, metrics, waveform, progress] { view.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 16, yRadius: 16)
        surfaceColor.setFill(); path.fill()
        (highlighted ? (slot == 0 ? purple : teal) : NSColor.white.withAlphaComponent(0.16)).setStroke()
        path.lineWidth = highlighted ? 2 : 1; path.stroke()
    }
    @objc func choose() {
        guard let window = window else { return }
        let picker = NSOpenPanel(); picker.allowedContentTypes = [.wav, .mp3]; picker.canChooseDirectories = false; picker.allowsMultipleSelection = false
        picker.beginSheetModal(for: window) { [weak self] result in
            guard let self = self, result == .OK, let url = picker.url else { return }
            self.onFiles?([url], self.slot)
        }
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) else { return [] }
        highlighted = true; return .copy
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { highlighted = false }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { true }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        highlighted = false
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard !urls.isEmpty else { return false }; onFiles?(urls, slot); return true
    }
}

final class DocumentView: NSView { override var isFlipped: Bool { true } }

final class AppDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    let output = AudioOutput()
    let worker = DispatchQueue(label: "local.blindmixab.prepare", qos: .userInitiated)
    var tracks: [PreparedTrack?] = [nil, nil]
    var jobs: [AnalysisJob?] = [nil, nil]
    var generations = [0, 0]
    var round = BlindRound()
    let cards = [TrackCard(slot: 0), TrackCard(slot: 1)]
    let modes = NSSegmentedControl(labels: ["A only", "B only", "Both", "Split"], trackingMode: .selectOne, target: nil, action: nil)
    let seek = NSSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
    let time = text("0:00.000 / 0:00.000", size: 14, weight: .medium, color: quiet)
    let matchButton = NSButton(checkboxWithTitle: "Match loudness", target: nil, action: nil)
    let blindButton = NSButton(checkboxWithTitle: "Blind mode", target: nil, action: nil)
    let loopButton = NSButton(checkboxWithTitle: "Loop", target: nil, action: nil)
    let gainLabel = text("Load two mixes to compare them at the same song position.", color: quiet)
    let modeLabel = text(ComparisonMode.a.explanation, color: quiet)
    let status = text("Drop one file on each card, or drop two files on either card.", color: quiet)
    let spread = NSSlider(value: 0.25, minValue: 0, maxValue: 1, target: nil, action: nil)
    let spreadLabel = text("Split separation: 25%", color: quiet)
    let offset = NSTextField(string: "0")
    let loopLabel = text("No loop set", size: 13, color: quiet)
    let volume = NSSlider(value: 0.5, minValue: 0, maxValue: 1, target: nil, action: nil)
    let preference = NSSegmentedControl(labels: ["Prefer A", "No preference", "Prefer B"], trackingMode: .selectOne, target: nil, action: nil)
    let notes = NSTextView()
    var playButton: NSButton!, pauseButton: NSButton!, stopButton: NSButton!, revealButton: NSButton!, roundButton: NSButton!, copyButton: NSButton!
    var loopIn = 0.0, loopOut = 0.0
    var timer: Timer?
    var keyboard: Any?
    var uiValidationDone = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular); NSApp.appearance = NSAppearance(named: .darkAqua)
        let menu = NSMenu(); let appItem = NSMenuItem(); let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Blind Mix A/B", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu; menu.addItem(appItem); NSApp.mainMenu = menu
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 840), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Blind Mix A/B"; window.minSize = NSSize(width: 840, height: 680); window.backgroundColor = canvas; window.isReleasedWhenClosed = false
        let scroll = NSScrollView(); scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true; scroll.drawsBackground = false; window.contentView = scroll
        let document = DocumentView(); document.translatesAutoresizingMaskIntoConstraints = false; scroll.documentView = document
        NSLayoutConstraint.activate([document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor), document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor), document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor)])
        let heading = stack([text("Blind Mix A/B", size: 30, weight: .bold), text("Hear the difference. Choose with your ears.", size: 16, color: quiet), text("Built by JermBubble", size: 13, weight: .medium, color: purple)], space: 5)
        let demo = button("Try demo pair", target: self, action: #selector(demoPair))
        let header = stack([heading, demo], vertical: false, space: 24)
        let cardRow = stack(cards, vertical: false, space: 16); cardRow.distribution = .fillEqually
        for card in cards { card.onFiles = { [weak self] urls, slot in self?.load(urls, into: slot) } }
        modes.target = self; modes.action = #selector(changeMode); modes.selectedSegment = 0; modes.controlSize = .large
        for i in 0..<4 { modes.setWidth(110, forSegment: i) }
        modeLabel.maximumNumberOfLines = 2; modeLabel.lineBreakMode = .byWordWrapping
        playButton = button("▶ Play", target: self, action: #selector(play))
        pauseButton = button("Ⅱ Pause", target: self, action: #selector(pause))
        stopButton = button("■ Stop", target: self, action: #selector(stop))
        volume.target = self; volume.action = #selector(changeVolume); volume.widthAnchor.constraint(equalToConstant: 145).isActive = true
        let transport = stack([playButton, pauseButton, stopButton, text("Output", color: quiet), volume, time], vertical: false, space: 14)
        seek.target = self; seek.action = #selector(changePosition); seek.isContinuous = false
        matchButton.state = .on; matchButton.target = self; matchButton.action = #selector(changeMatching)
        blindButton.target = self; blindButton.action = #selector(changeBlind)
        revealButton = button("Reveal mixes", target: self, action: #selector(reveal))
        roundButton = button("New blind round", target: self, action: #selector(newRound))
        let options = stack([matchButton, blindButton, revealButton, roundButton], vertical: false, space: 22)
        spread.target = self; spread.action = #selector(changeSpread); spread.widthAnchor.constraint(equalToConstant: 145).isActive = true
        offset.font = .monospacedDigitSystemFont(ofSize: 14, weight: .regular); offset.widthAnchor.constraint(equalToConstant: 86).isActive = true
        let formatter = NumberFormatter(); formatter.minimum = -30000; formatter.maximum = 30000; formatter.maximumFractionDigits = 3; formatter.numberStyle = .decimal
        offset.formatter = formatter; offset.target = self; offset.action = #selector(changeOffset)
        let compareOptions = stack([spreadLabel, spread, text("Original B offset (ms)", color: quiet), offset, text("+ advances file 2", size: 13, color: quiet)], vertical: false, space: 12)
        loopButton.target = self; loopButton.action = #selector(changeLoop)
        let loopRow = stack([loopButton, button("Set loop in", target: self, action: #selector(setLoopIn)), button("Set loop out", target: self, action: #selector(setLoopOut)), button("Clear loop", target: self, action: #selector(clearLoop)), loopLabel], vertical: false, space: 12)
        preference.selectedSegment = -1
        copyButton = button("Copy comparison", target: self, action: #selector(copyComparison))
        let preferenceRow = stack([text("Your preference", weight: .medium), preference, copyButton], vertical: false, space: 18)
        let noteScroll = NSScrollView(); noteScroll.hasVerticalScroller = true; noteScroll.borderType = .bezelBorder
        notes.font = .systemFont(ofSize: 14); notes.textColor = .labelColor; notes.backgroundColor = surfaceColor; notes.isRichText = false; notes.isVerticallyResizable = true
        notes.textContainerInset = NSSize(width: 10, height: 8); notes.autoresizingMask = [.width]; notes.textContainer?.widthTracksTextView = true
        noteScroll.documentView = notes; noteScroll.heightAnchor.constraint(equalToConstant: 75).isActive = true
        status.maximumNumberOfLines = 3; status.lineBreakMode = .byWordWrapping
        gainLabel.maximumNumberOfLines = 2; gainLabel.lineBreakMode = .byWordWrapping
        let content = stack([header, cardRow, modes, modeLabel, transport, seek, options, gainLabel, compareOptions, loopRow,
                             preferenceRow, text("Listening notes", size: 14, weight: .medium), noteScroll, status,
                             text("Space: play/pause · 1–4: audition modes · WAV/MP3 · All audio stays on this Mac", size: 13, color: quiet)], space: 14)
        content.translatesAutoresizingMaskIntoConstraints = false; document.addSubview(content)
        NSLayoutConstraint.activate([content.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 28), content.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -28), content.topAnchor.constraint(equalTo: document.topAnchor, constant: 25), content.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -25)])
        for view in [cardRow, modeLabel, seek, gainLabel, noteScroll, status] { view.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true }
        keyboard = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self, NSApp.keyWindow === self.window,
                  !(self.window.firstResponder is NSTextView), event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return event }
            if event.charactersIgnoringModifiers == " " { self.output.isPlaying ? self.pause() : self.play(); return nil }
            if let string = event.charactersIgnoringModifiers, let number = Int(string), (1...4).contains(number), self.output.core.ready {
                self.modes.selectedSegment = number - 1; self.changeMode(); return nil
            }
            return event
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in self?.tick() }
        updateControls(); window.center(); window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
        if Bundle.main.url(forResource: "UI-Validation", withExtension: "flag") != nil { demoPair() }
    }

    func load(_ urls: [URL], into slot: Int) {
        guard urls.count == 1 || urls.count == 2 else { message("Drop one file on each card, or exactly two files together."); return }
        output.stop(); round.reset(); blindButton.state = .off; preference.selectedSegment = -1
        output.core.configure(swapped: false); output.core.setTracks([])
        loopButton.state = .off; loopIn = 0; loopOut = 0; offset.stringValue = "0"
        for (index, url) in urls.enumerated() {
            let target = urls.count == 2 ? index : slot
            jobs[target]?.cancel(); generations[target] += 1; let generation = generations[target]
            let job = AnalysisJob(); jobs[target] = job; tracks[target] = nil
            let card = cards[target]
            card.filename.stringValue = url.lastPathComponent; card.filename.toolTip = url.path
            card.metadata.stringValue = "Measuring loudness and preparing playback…"; card.metrics.stringValue = "Your original file stays unchanged."
            card.waveform.values = []; card.waveform.concealed = false; card.progress.doubleValue = 0
            worker.async { [weak self] in
                let result = Result { try TrackPreparer.prepare(url, job: job) { fraction in
                    DispatchQueue.main.async { [weak self] in
                        guard let self = self, self.generations[target] == generation else { return }
                        self.cards[target].progress.doubleValue = fraction
                    }
                } }
                DispatchQueue.main.async { [weak self] in
                    guard let self = self, self.generations[target] == generation else { return }
                    switch result {
                    case .success(let track):
                        self.tracks[target] = track
                        if let a = self.tracks[0], let b = self.tracks[1] {
                            self.output.core.setTracks([a, b]); self.loopOut = Double(self.output.core.durationFrames) / PreparedTrack.rate
                            self.seek.maxValue = max(0.001, self.loopOut); self.updateGainPlan()
                            self.message(abs(a.duration - b.duration) > 0.05 ? "The mixes have different lengths. The shorter mix becomes silent after its end. Align the musical start with B offset if needed." : "Ready. Both mixes share one playback clock. Use A/B for a clean comparison.")
                        }
                    case .failure(let error):
                        if !(error is AnalysisCancelled) { self.cards[target].metadata.stringValue = "Couldn’t prepare this file"; self.cards[target].metrics.stringValue = error.localizedDescription; self.message(error.localizedDescription, error: true) }
                    }
                    self.refreshCards(); self.updateControls(); self.validateUIIfRequested()
                }
            }
        }
        refreshCards(); updateControls(); message("Preparing both mixes. Playback will be available when both are ready.")
    }

    func refreshCards() {
        for label in 0..<2 {
            let physical = round.source(for: label)
            guard let track = tracks[physical] else { continue }
            let card = cards[label]
            card.filename.stringValue = round.visibleName(for: label, names: tracks.map { $0?.sourceURL.lastPathComponent ?? "No mix" })
            card.filename.toolTip = round.hidden ? nil : track.sourceURL.path
            card.metadata.stringValue = round.hidden ? "Source details hidden for this round" : "\(clock(track.duration)) · \(track.analysis.audio.rateLabel) · \(track.analysis.audio.channelLabel)"
            card.metrics.stringValue = round.hidden ? "Listen, choose a preference, then reveal." : (track.playbackLUFS.map { String(format: "%.1f LUFS · stereo playback", $0) } ?? "No gated loudness value · matching unavailable")
            card.progress.doubleValue = 1; card.waveform.values = track.waveform; card.waveform.concealed = round.hidden
        }
    }
    func updateControls() {
        let ready = output.core.ready
        playButton?.isEnabled = ready && !output.isPlaying; pauseButton?.isEnabled = output.isPlaying; stopButton?.isEnabled = ready
        modes.isEnabled = ready; seek.isEnabled = ready; blindButton.isEnabled = ready
        revealButton?.isEnabled = ready && round.hidden; roundButton?.isEnabled = ready; copyButton?.isEnabled = ready
        preference.isEnabled = ready; offset.isEnabled = ready && !round.hidden
        spread.isEnabled = ready && modes.selectedSegment == 3
        loopButton.isEnabled = ready
        if ready { updateGainLabel() }
    }
    func message(_ value: String, error: Bool = false) { status.stringValue = value; status.textColor = error ? .systemOrange : quiet }
    func updateGainPlan() { output.core.configure(match: matchButton.state == .on); updateGainLabel() }
    func updateGainLabel() {
        guard let gain = output.core.gains else { return }
        if round.hidden { gainLabel.stringValue = matchButton.state == .on && gain.matchingAvailable ? "Loudness matched · names, waveforms, and measurements hidden until reveal." : "Original relative levels · source details hidden until reveal."; return }
        let values = round.swapped ? [gain.sourceB, gain.sourceA] : [gain.sourceA, gain.sourceB]
        let matching = matchButton.state == .on ? (gain.matchingAvailable ? "Matched to the quieter playback LUFS" : "Matching unavailable: a mix is too short, silent, or below the gate") : "Original relative levels"
        gainLabel.stringValue = matching + String(format: " · A %+.1f dB · B %+.1f dB · common headroom trim %.1f dB", 20 * log10(values[0]), 20 * log10(values[1]), 20 * log10(gain.common))
    }
    func tick() {
        let seconds = output.seconds
        if NSEvent.pressedMouseButtons == 0 { seek.doubleValue = seconds }
        time.stringValue = "\(clock(seconds)) / \(clock(Double(output.core.durationFrames) / PreparedTrack.rate))"
        for label in 0..<2 {
            let physical = round.source(for: label)
            if let track = tracks[physical] { cards[label].waveform.position = (seconds + (physical == 1 ? offset.doubleValue / 1000 : 0)) / max(0.001, track.duration) }
        }
        if output.isPlaying, output.core.loopRange == nil, output.currentFrame >= output.core.durationFrames { output.pause() }
        updateControls()
    }
    @objc func play() { do { try output.play(); updateControls() } catch { message(error.localizedDescription, error: true) } }
    @objc func pause() { output.pause(); updateControls() }
    @objc func stop() { output.stop(); tick() }
    @objc func changePosition() { do { try output.seek(seconds: seek.doubleValue) } catch { message(error.localizedDescription, error: true) } }
    @objc func changeMode() { guard let mode = ComparisonMode(rawValue: modes.selectedSegment) else { return }; output.core.configure(mode: mode); modeLabel.stringValue = mode.explanation; updateControls() }
    @objc func changeVolume() { output.core.configure(volume: volume.doubleValue) }
    @objc func changeMatching() { updateGainPlan() }
    @objc func changeSpread() { output.core.configure(spread: spread.doubleValue); spreadLabel.stringValue = "Split separation: \(Int(spread.doubleValue * 100))%" }
    @objc func changeOffset() { do { try output.setOffset(milliseconds: offset.doubleValue); seek.maxValue = max(0.001, Double(output.core.durationFrames) / PreparedTrack.rate); if loopButton.state == .on { try applyLoop() } } catch { message(error.localizedDescription, error: true) } }
    @objc func changeBlind() { if blindButton.state == .on { newRound() } else { reveal() } }
    @objc func newRound() { guard output.core.ready else { return }; round.start(); blindButton.state = .on; preference.selectedSegment = -1; output.core.configure(swapped: round.swapped); refreshCards(); updateControls(); message("Blind round started. File identities, waveforms, and measurements are hidden.") }
    @objc func reveal() { round.reveal(); blindButton.state = .off; refreshCards(); updateControls(); message("Mix identities revealed. A and B keep their assignments from this round.") }
    @objc func setLoopIn() { loopIn = output.seconds; if loopOut <= loopIn { loopOut = Double(output.core.durationFrames) / PreparedTrack.rate }; changeLoop() }
    @objc func setLoopOut() { loopOut = output.seconds; changeLoop() }
    @objc func changeLoop() { do { try applyLoop() } catch { loopButton.state = .off; message(error.localizedDescription, error: true) } }
    func applyLoop() throws {
        loopLabel.stringValue = "\(clock(loopIn)) – \(clock(loopOut))"
        guard loopButton.state == .on else { try output.setLoop(nil); return }
        guard loopOut - loopIn >= 0.01 else { throw InspectionError("Set loop out after loop in (at least 10 ms apart).") }
        let end = min(Int64(loopOut * PreparedTrack.rate), output.core.durationFrames)
        let start = Int64(loopIn * PreparedTrack.rate)
        guard end > start else { throw InspectionError("The loop falls outside the current comparison.") }
        try output.setLoop(start..<end)
    }
    @objc func clearLoop() { loopButton.state = .off; loopIn = 0; loopOut = Double(output.core.durationFrames) / PreparedTrack.rate; loopLabel.stringValue = "No loop set"; do { try output.setLoop(nil) } catch { message(error.localizedDescription, error: true) } }
    @objc func demoPair() {
        guard let a = Bundle.main.url(forResource: "demo_mix_A", withExtension: "wav"), let b = Bundle.main.url(forResource: "demo_mix_B", withExtension: "wav") else { message("Demo files are missing.", error: true); return }
        load([a, b], into: 0)
    }
    @objc func copyComparison() {
        guard output.core.ready else { return }
        let names = tracks.map { $0?.sourceURL.lastPathComponent ?? "No file" }
        let chosen = preference.selectedSegment >= 0 ? ["Prefer A", "No preference", "Prefer B"][preference.selectedSegment] : "Not recorded"
        let report = "Blind Mix A/B\nA: \(round.visibleName(for: 0, names: names))\nB: \(round.visibleName(for: 1, names: names))\nPreference: \(chosen)\nMode: \(ComparisonMode(rawValue: modes.selectedSegment)?.title ?? "A")\n\(gainLabel.stringValue)\nB offset: \(offset.stringValue) ms\nPosition: \(clock(output.seconds))\n\nNotes:\n\(notes.string)"
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(report, forType: .string); message("Comparison copied.")
    }
    /// Developer-only in-process UI validation; enabled by a temporary bundle flag.
    /// Only the app's own bundled demo pair is eligible, and no sound is played.
    func validateUIIfRequested() {
        guard !uiValidationDone, Bundle.main.url(forResource: "UI-Validation", withExtension: "flag") != nil,
              output.core.ready, let a = tracks[0], let b = tracks[1],
              a.sourceURL == Bundle.main.url(forResource: "demo_mix_A", withExtension: "wav"),
              b.sourceURL == Bundle.main.url(forResource: "demo_mix_B", withExtension: "wav") else { return }
        uiValidationDone = true
        let scroll = window.contentView as! NSScrollView
        let document = scroll.documentView!
        document.layoutSubtreeIfNeeded()
        var checks: [String: Bool] = ["pair_ready": output.core.ready, "play_enabled": playButton.isEnabled, "pause_disabled": !pauseButton.isEnabled]
        let controls: [NSView] = [cards[0], cards[1], modes, seek, matchButton, copyButton!, offset]
        for (index, view) in controls.enumerated() {
            let frame = view.convert(view.bounds, to: document)
            checks["control_\(index)_fits_width"] = frame.minX >= -1 && frame.maxX <= document.bounds.width + 1 && frame.height > 0
        }
        round.start(swap: true); blindButton.state = .on; output.core.configure(swapped: true); refreshCards(); updateControls()
        checks["blind_hides_names"] = cards.allSatisfy { !$0.filename.stringValue.contains("demo_mix") && $0.filename.toolTip == nil }
        checks["blind_hides_waveforms"] = cards.allSatisfy { $0.waveform.concealed }
        checks["blind_hides_metrics"] = cards.allSatisfy { !$0.metrics.stringValue.contains("LUFS") }
        reveal(); checks["reveal_preserves_mapping"] = round.swapped && cards[0].filename.stringValue == "demo_mix_B.wav"
        modes.selectedSegment = 3; changeMode(); checks["split_controls_enabled"] = spread.isEnabled
        round.reset(); blindButton.state = .off; output.core.configure(swapped: false); modes.selectedSegment = 0; changeMode(); refreshCards(); updateControls()
        checks["split_controls_disabled_in_solo"] = !spread.isEnabled
        document.layoutSubtreeIfNeeded()
        if let image = document.bitmapImageRepForCachingDisplay(in: document.bounds) {
            document.cacheDisplay(in: document.bounds, to: image)
            if let png = image.representation(using: .png, properties: [:]) { try? png.write(to: TrackCache.root.appendingPathComponent("UI-Validation.png")) }
        }
        let result: [String: Any] = ["checks": checks, "passed": checks.values.allSatisfy { $0 }, "document_width": document.bounds.width, "document_height": document.bounds.height]
        if let json = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]) { try? json.write(to: TrackCache.root.appendingPathComponent("UI-Validation.json")) }
        message("Demo pair ready. Press Play to listen; no audio has started automatically.")
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) {
        jobs.forEach { $0?.cancel() }; timer?.invalidate(); output.stop(); output.core.setTracks([]); tracks = [nil, nil]
        if let keyboard = keyboard { NSEvent.removeMonitor(keyboard) }; TrackCache.cleanup()
    }
}

@main struct BlindMixAB {
    static func main() {
        if NativeDiagnostics.run() { return }
        let app = NSApplication.shared; let delegate = AppDelegate(); app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
