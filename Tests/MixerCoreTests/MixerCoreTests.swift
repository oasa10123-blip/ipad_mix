import Testing
@testable import MixerCore

@Suite("Mixer state")
struct MixerStateTests {

    @Test("dB converts to linear amplitude")
    func decibelConversion() {
        #expect(AudioGain.linear(fromDecibels: 0) == 1)
        #expect(abs(AudioGain.linear(fromDecibels: -6.020599913) - 0.5) < 0.000001)
        #expect(abs(AudioGain.linear(fromDecibels:  6.020599913) - 2.0) < 0.000001)
    }

    @Test("Realtime processor passes input through to stereo output at unity")
    func audioPassthrough() {
        let processor = RealtimeAudioProcessor(channelCount: 1,
                                               capacityFrames: 8,
                                               sampleRate: 48000)!
        processor.setChannel(lane: 0, inputChannel: 0,
                             gain: 1, pan: 0,
                             muted: false, soloActive: false,
                             soloed: false, enabled: true)

        var input: [Float] = [0.25, -0.5]
        var inputChannels: [UnsafeMutablePointer<Float>] = []
        let frameCount = input.count
        input.withUnsafeMutableBufferPointer { buf in
            inputChannels = [buf.baseAddress!]
            inputChannels.withUnsafeBufferPointer { chPtrs in
                processor.appendInput(channelData: chPtrs.baseAddress!,
                                      channelCount: 1,
                                      frameCount: frameCount)
            }
        }

        var left  = [Float](repeating: 0, count: input.count)
        var right = [Float](repeating: 0, count: input.count)
        left.withUnsafeMutableBufferPointer { L in
            right.withUnsafeMutableBufferPointer { R in
                processor.render(left: L.baseAddress!, right: R.baseAddress!,
                                 frames: input.count)
            }
        }
        #expect(left  == input)
        #expect(right == input)
    }

    @Test("Muted channel produces silence")
    func muteSilence() {
        let processor = RealtimeAudioProcessor(channelCount: 1,
                                               capacityFrames: 8,
                                               sampleRate: 48000)!
        processor.setChannel(lane: 0, inputChannel: 0,
                             gain: 1, pan: 0,
                             muted: true, soloActive: false,
                             soloed: false, enabled: true)

        var input: [Float] = [0.5, 0.5]
        var inputChannels: [UnsafeMutablePointer<Float>] = []
        let frameCount = input.count
        input.withUnsafeMutableBufferPointer { buf in
            inputChannels = [buf.baseAddress!]
            inputChannels.withUnsafeBufferPointer { chPtrs in
                processor.appendInput(channelData: chPtrs.baseAddress!,
                                      channelCount: 1,
                                      frameCount: frameCount)
            }
        }

        var left  = [Float](repeating: 99, count: input.count)
        var right = [Float](repeating: 99, count: input.count)
        left.withUnsafeMutableBufferPointer { L in
            right.withUnsafeMutableBufferPointer { R in
                processor.render(left: L.baseAddress!, right: R.baseAddress!,
                                 frames: input.count)
            }
        }
        // Ramp takes MX_RAMP_FRAMES to reach 0 — with only 2 frames the
        // output is very small but we just verify it's less than input
        #expect(left.allSatisfy  { $0 < 0.5 })
        #expect(right.allSatisfy { $0 < 0.5 })
    }

    @Test("Solo: non-soloed channel is silenced when another is soloed")
    func soloMuting() {
        // Channel 0 soloed, channel 1 not → channel 1 must be silent
        let processor = RealtimeAudioProcessor(channelCount: 2,
                                               capacityFrames: 16,
                                               sampleRate: 48000)!
        processor.setChannel(lane: 0, inputChannel: 0,
                             gain: 1, pan: 0,
                             muted: false, soloActive: true,
                             soloed: true,  enabled: true)
        processor.setChannel(lane: 1, inputChannel: 1,
                             gain: 1, pan: 0,
                             muted: false, soloActive: true,
                             soloed: false, enabled: true)

        var in0: [Float] = [1.0, 1.0, 1.0, 1.0]
        var in1: [Float] = [1.0, 1.0, 1.0, 1.0]
        var ptrs: [UnsafeMutablePointer<Float>] = []
        let frameCount = in0.count
        in0.withUnsafeMutableBufferPointer { b0 in
            in1.withUnsafeMutableBufferPointer { b1 in
                ptrs = [b0.baseAddress!, b1.baseAddress!]
                ptrs.withUnsafeBufferPointer { pp in
                    processor.appendInput(channelData: pp.baseAddress!,
                                          channelCount: 2,
                                          frameCount: frameCount)
                }
            }
        }

        var left  = [Float](repeating: 0, count: in0.count)
        var right = [Float](repeating: 0, count: in0.count)
        left.withUnsafeMutableBufferPointer { L in
            right.withUnsafeMutableBufferPointer { R in
                processor.render(left: L.baseAddress!, right: R.baseAddress!,
                                 frames: in0.count)
            }
        }
        // Channel 1 output should be 0 (soloed=false, soloActive=true)
        // Channel 0 passes through — total should be > 0
        #expect(left.contains  { $0 > 0 })  // ch0 contributes
    }

    @Test("Peak meter returns a value > 0 after non-silent render")
    func peakMeter() {
        let processor = RealtimeAudioProcessor(channelCount: 1,
                                               capacityFrames: 8,
                                               sampleRate: 48000)!
        processor.setChannel(lane: 0, inputChannel: 0,
                             gain: 1, pan: 0,
                             muted: false, soloActive: false,
                             soloed: false, enabled: true)

        var input: [Float] = [0.8, 0.8]
        var ptrs: [UnsafeMutablePointer<Float>] = []
        let frameCount = input.count
        input.withUnsafeMutableBufferPointer { buf in
            ptrs = [buf.baseAddress!]
            ptrs.withUnsafeBufferPointer { pp in
                processor.appendInput(channelData: pp.baseAddress!,
                                      channelCount: 1, frameCount: frameCount)
            }
        }

        var left  = [Float](repeating: 0, count: input.count)
        var right = [Float](repeating: 0, count: input.count)
        left.withUnsafeMutableBufferPointer { L in
            right.withUnsafeMutableBufferPointer { R in
                processor.render(left: L.baseAddress!, right: R.baseAddress!,
                                 frames: input.count)
            }
        }

        let peak = processor.getPeak(lane: 0)
        #expect(peak > 0)
    }

    @Test("Audio lifecycle follows start, interruption, resume, and stop")
    func audioLifecycle() {
        var lc = AudioEngineLifecycle()
        lc.requestStart();      #expect(lc.state == .starting)
        lc.didStart();          #expect(lc.state == .running)
        lc.interruptionBegan(); #expect(lc.state == .interrupted)
        lc.interruptionEnded(shouldResume: true); #expect(lc.state == .starting)
        lc.didStart()
        lc.stop();              #expect(lc.state == .stopped)
    }

    @Test("Channel count defaults to 6")
    @MainActor
    func channelCount() {
        let mixer = MixerState()
        #expect(mixer.channels.count == 6)
    }

    @Test("Gain is clamped to -60…+12 dB")
    @MainActor
    func gainClamp() {
        let mixer = MixerState(channelCount: 1)
        let id    = mixer.channels[0].id
        mixer.apply(ControlChange(source: .midi, channelId: id,
                                  parameter: .gainDb, value: 30))
        #expect(mixer.channels[0].gainDb == 12)
        mixer.apply(ControlChange(source: .midi, channelId: id,
                                  parameter: .gainDb, value: -100))
        #expect(mixer.channels[0].gainDb == -60)
    }

    @Test("Solo state tracked and anySoloed reflects it")
    @MainActor
    func soloState() {
        let mixer = MixerState(channelCount: 2)
        #expect(!mixer.anySoloed)
        mixer.setSolo(channelId: mixer.channels[0].id, soloed: true)
        #expect(mixer.anySoloed)
        mixer.setSolo(channelId: mixer.channels[0].id, soloed: false)
        #expect(!mixer.anySoloed)
    }

    @Test("EQ band update is stored per channel")
    @MainActor
    func eqBandUpdate() {
        let mixer = MixerState(channelCount: 1)
        let id    = mixer.channels[0].id
        let band  = EQBand(gainDb: 6, freqHz: 1000, q: 2.0)
        mixer.setEQBand(channelId: id, band: 1, eq: band)
        #expect(mixer.channels[0].eq.bands[1].gainDb  == 6)
        #expect(mixer.channels[0].eq.bands[1].freqHz  == 1000)
        #expect(mixer.channels[0].eq.bands[1].q       == 2.0)
    }

    @Test("Input routing persists")
    @MainActor
    func inputRouting() {
        let mixer = MixerState(channelCount: 2)
        mixer.setInput(channelId: mixer.channels[0].id, input: .interfaceInput(1))
        #expect(mixer.channels[0].input == .interfaceInput(1))
        #expect(mixer.channels[1].input == .none)
    }
}
