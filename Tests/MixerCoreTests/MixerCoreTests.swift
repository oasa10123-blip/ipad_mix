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

    @Test("Muted channel produces silence after the gain ramp completes")
    func muteSilence() {
        let processor = RealtimeAudioProcessor(channelCount: 1,
                                               capacityFrames: 256,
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

        var left  = [Float](repeating: 0, count: input.count)
        var right = [Float](repeating: 0, count: input.count)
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

        // After the ramp window has elapsed the channel must be silent.
        let rampFrames = 64
        var silence = [Float](repeating: 0, count: rampFrames)
        var silenceChannels: [UnsafeMutablePointer<Float>] = []
        silence.withUnsafeMutableBufferPointer { buf in
            silenceChannels = [buf.baseAddress!]
            silenceChannels.withUnsafeBufferPointer { chPtrs in
                processor.appendInput(channelData: chPtrs.baseAddress!,
                                      channelCount: 1,
                                      frameCount: rampFrames)
            }
        }
        var quietLeft  = [Float](repeating: 1, count: rampFrames)
        var quietRight = [Float](repeating: 1, count: rampFrames)
        quietLeft.withUnsafeMutableBufferPointer { L in
            quietRight.withUnsafeMutableBufferPointer { R in
                processor.render(left: L.baseAddress!, right: R.baseAddress!,
                                 frames: rampFrames)
            }
        }
        #expect(quietLeft.dropFirst(62).allSatisfy  { $0 == 0 })
        #expect(quietRight.dropFirst(62).allSatisfy { $0 == 0 })
    }

    @Test("Solo: non-soloed channel contributes nothing once ramps settle")
    func soloMuting() {
        // Channel 0 soloed, channel 1 not → channel 1 must be silent
        let processor = RealtimeAudioProcessor(channelCount: 2,
                                               capacityFrames: 256,
                                               sampleRate: 48000)!
        processor.setChannel(lane: 0, inputChannel: 0,
                             gain: 1, pan: 0,
                             muted: false, soloActive: true,
                             soloed: true,  enabled: true)
        processor.setChannel(lane: 1, inputChannel: 1,
                             gain: 1, pan: 0,
                             muted: false, soloActive: true,
                             soloed: false, enabled: true)

        let frames = 64
        var in0 = [Float](repeating: 0.5, count: frames)
        var in1 = [Float](repeating: 1.0, count: frames)
        var ptrs: [UnsafeMutablePointer<Float>] = []
        in0.withUnsafeMutableBufferPointer { b0 in
            in1.withUnsafeMutableBufferPointer { b1 in
                ptrs = [b0.baseAddress!, b1.baseAddress!]
                ptrs.withUnsafeBufferPointer { pp in
                    processor.appendInput(channelData: pp.baseAddress!,
                                          channelCount: 2,
                                          frameCount: frames)
                }
            }
        }

        var left  = [Float](repeating: 0, count: frames)
        var right = [Float](repeating: 0, count: frames)
        left.withUnsafeMutableBufferPointer { L in
            right.withUnsafeMutableBufferPointer { R in
                processor.render(left: L.baseAddress!, right: R.baseAddress!,
                                 frames: frames)
            }
        }
        // Once the gain ramp has fully settled (last frames of the window),
        // the mix contains channel 0 only: those frames must equal the
        // channel 0 sample and carry no channel 1 contribution.
        for frame in 63..<frames {
            #expect(abs(left[frame]  - 0.5) < 0.0005)
            #expect(abs(right[frame] - 0.5) < 0.0005)
        }
    }

    @Test("Master bus soft-clips hot mixes instead of hard overflow")
    func softClipLimit() {
        let processor = RealtimeAudioProcessor(channelCount: 1,
                                               capacityFrames: 128,
                                               sampleRate: 48000)!
        // +12 dB on a near-full-scale input pushes the raw mix past ±1.
        processor.setChannel(lane: 0, inputChannel: 0,
                             gain: Float(AudioGain.linear(fromDecibels: 12)),
                             pan: 0,
                             muted: false, soloActive: false,
                             soloed: false, enabled: true)

        let frames = 64
        var input = [Float](repeating: 0.9, count: frames)
        var ptrs: [UnsafeMutablePointer<Float>] = []
        input.withUnsafeMutableBufferPointer { buf in
            ptrs = [buf.baseAddress!]
            ptrs.withUnsafeBufferPointer { pp in
                processor.appendInput(channelData: pp.baseAddress!,
                                      channelCount: 1, frameCount: frames)
            }
        }

        var left  = [Float](repeating: 0, count: frames)
        var right = [Float](repeating: 0, count: frames)
        left.withUnsafeMutableBufferPointer { L in
            right.withUnsafeMutableBufferPointer { R in
                processor.render(left: L.baseAddress!, right: R.baseAddress!,
                                 frames: frames)
            }
        }

        // Settled frames must be limited into the (0.9, 1.0] band —
        // loud, but never above digital full scale.
        for frame in 40..<frames {
            #expect(left[frame] > 0.89 && left[frame] <= 1.0)
            #expect(right[frame] > 0.89 && right[frame] <= 1.0)
        }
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

    @Test("Channel count defaults to 2")
    @MainActor
    func channelCount() {
        let mixer = MixerState()
        #expect(mixer.channels.count == 2)
    }

    @Test("Gain is clamped to -60…+12 dB")
    @MainActor
    func gainClamp() {
        let mixer = MixerState(channelCount: 1)
        let id    = mixer.channels[0].id
        mixer.apply(ControlChange(source: .midi, channelId: id,
                                  parameter: .gainDb, value: 30))
        #expect(mixer.channels[0].faderDb == 12)
        mixer.apply(ControlChange(source: .midi, channelId: id,
                                  parameter: .gainDb, value: -100))
        #expect(mixer.channels[0].faderDb == -60)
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

    @Test("EQ Q is clamped to 0.1…10")
    @MainActor
    func eqQClamp() {
        let mixer = MixerState(channelCount: 1)
        let id = mixer.channels[0].id
        mixer.setEQBand(channelId: id, band: 0,
                        eq: EQBand(gainDb: 0, freqHz: 80, q: 0))
        #expect(mixer.channels[0].eq.bands[0].q == 0.1)
        mixer.setEQBand(channelId: id, band: 0,
                        eq: EQBand(gainDb: 0, freqHz: 80, q: 20))
        #expect(mixer.channels[0].eq.bands[0].q == 10)
    }

    @Test("Input trim and post fader are independent")
    @MainActor
    func separateGainStages() {
        let mixer = MixerState(channelCount: 1)
        let id = mixer.channels[0].id
        mixer.apply(ControlChange(source: .touch, channelId: id,
                                  parameter: .inputGainDb, value: 12))
        mixer.apply(ControlChange(source: .touch, channelId: id,
                                  parameter: .faderDb, value: -12))
        #expect(mixer.channels[0].inputGainDb == 12)
        #expect(mixer.channels[0].faderDb == -12)
    }

    @Test("Gate parameters are clamped")
    @MainActor
    func gateClamp() {
        let mixer = MixerState(channelCount: 1)
        let id = mixer.channels[0].id
        mixer.setGate(channelId: id, gate: ChannelGate(
            enabled: true,
            thresholdDb: 20,
            attackMilliseconds: 0,
            releaseMilliseconds: 1,
            rangeDb: -100
        ))
        #expect(mixer.channels[0].gate.thresholdDb == 0)
        #expect(mixer.channels[0].gate.attackMilliseconds == 0.1)
        #expect(mixer.channels[0].gate.releaseMilliseconds == 10)
        #expect(mixer.channels[0].gate.rangeDb == -80)
    }

    @Test("Input routing persists")
    @MainActor
    func inputRouting() {
        let mixer = MixerState(channelCount: 2)
        #expect(mixer.channels[0].input == .interfaceInput(0))
        #expect(mixer.channels[1].input == .interfaceInput(1))
        mixer.setInput(channelId: mixer.channels[0].id, input: .interfaceInput(1))
        #expect(mixer.channels[0].input == .interfaceInput(1))
        #expect(mixer.channels[1].input == .interfaceInput(1))
        mixer.setInput(channelId: mixer.channels[0].id, input: .interfaceInput(0))
        #expect(mixer.channels[0].input == .interfaceInput(0))
        #expect(mixer.channels[1].input == .interfaceInput(1))
    }
}
