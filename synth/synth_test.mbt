///|
fn build_sine_sf2() -> @sf2.SoundFont raise @sf2.Sf2Error {
  let builder = @sf2.Sf2Builder::new(bank_name="Sine Test Bank")
  let sr = 44100
  let cycle_len = 100 // 441 Hz at 44100 Hz -> close to A4
  let pcm : Array[Int32] = []
  for i in 0..<cycle_len {
    let angle = 2.0 * @math.PI * i.to_double() / cycle_len.to_double()
    pcm.push((@math.sin(angle) * 28000.0).to_int())
  }
  let smp = builder.add_sample(
    "Sine441",
    pcm,
    sr,
    69,
    loop_start=0,
    loop_end=cycle_len,
  )
  let inst_idx = builder.add_instrument("SineLead", [
    {
      generators: [
        @sf2.gen_range(@sf2.GEN_KEY_RANGE, 0, 127),
        @sf2.gen_range(@sf2.GEN_VEL_RANGE, 0, 127),
        @sf2.gen_val(@sf2.GEN_SAMPLE_MODES, 1),
        @sf2.gen_val(@sf2.GEN_ATTACK_VOL_ENV, -12000),
        @sf2.gen_val(@sf2.GEN_RELEASE_VOL_ENV, -2400),
        @sf2.gen_val(@sf2.GEN_SAMPLE_ID, smp),
      ],
      modulators: [],
    },
  ])
  builder.add_preset("Sine Preset", 0, 0, [
    {
      generators: [
        @sf2.gen_range(@sf2.GEN_KEY_RANGE, 0, 127),
        @sf2.gen_val(@sf2.GEN_INSTRUMENT, inst_idx),
      ],
      modulators: [],
    },
  ])
  @sf2.parse_sf2(builder.build())
}

///|
test "SF2 math unit conversions match spec" {
  let a4 = @synth.midi_note_to_hertz(69.0)
  inspect((a4 - 440.0).abs() < 1.0e-9, content="true")
  let fc = @synth.cents_to_hertz(6900.0)
  // 8.176 * 2^(6900/1200) = 440.005...
  inspect((fc - 440.0).abs() < 0.05, content="true")
  let t0 = @synth.timecents_to_seconds(0.0)
  inspect((t0 - 1.0).abs() < 1.0e-9, content="true")
  let half_db = @synth.centibels_to_linear(200.0) // -20 dB = 0.1
  inspect((half_db - 0.1).abs() < 1.0e-9, content="true")
}

///|
test "VolumeEnvelope DAHDSR progression and release" {
  let env = @synth.VolumeEnvelope::new(1000)
  env.start(0.01, 0.02, 0.01, 0.05, 12.0, 0.05)
  debug_inspect(env.stage(), content="Delay")
  ignore(env.process(15))
  debug_inspect(env.stage(), content="Attack")
  ignore(env.process(20))
  debug_inspect(env.stage(), content="Hold")
  ignore(env.process(5))
  debug_inspect(env.stage(), content="Decay")
  ignore(env.process(10))
  debug_inspect(env.stage(), content="Sustain")
  env.release()
  debug_inspect(env.stage(), content="Release")
  let mut alive = true
  for _ in 0..<20 {
    alive = env.process(50)
  }
  inspect(alive, content="false")
  debug_inspect(env.stage(), content="Finished")
}

///|
test "Synthesizer polyphonic note rendering, sustain pedal, and WAV export" {
  let sf = build_sine_sf2()
  let settings = @synth.SynthSettings::default(sample_rate=44100)
  let synth = @synth.Synthesizer::new(sf, settings~)
  synth.note_on(0, 69, 100)
  synth.note_on(0, 73, 90)
  inspect(synth.active_voice_count(), content="2")

  let n = 4096
  let left = FixedArray::make(n, 0.0)
  let right = FixedArray::make(n, 0.0)
  synth.render(left, right, n)
  let mut peak = 0.0
  for i in 0..<n {
    let a = left[i].abs()
    if a > peak {
      peak = a
    }
  }
  inspect(peak > 0.01 && peak <= 1.0, content="true")

  // Hold pedal keeps released note 69 alive alongside note 73
  synth.process_midi_message(0, 0xB0, 64, 127)
  synth.note_off(0, 69)
  inspect(synth.active_voice_count(), content="2")
  // Release hold pedal allows note 69 release tail to finish while note 73 stays playing
  synth.process_midi_message(0, 0xB0, 64, 0)
  for _ in 0..<20 {
    synth.render(left, right, n)
  }
  inspect(synth.active_voice_count(), content="1")
  // Release note 73 and verify all voices finish cleanly
  synth.note_off(0, 73)
  for _ in 0..<20 {
    synth.render(left, right, n)
  }
  inspect(synth.active_voice_count(), content="0")

  let wav = @synth.encode_wav_pcm16(left, right, 256, 44100)
  inspect(wav.length(), content="1068")
}

///|
test "exclusive class chokes prior note and polyphony cap steals voices" {
  let sb = @sf2.Sf2Builder::new(bank_name="Drum Choke Bank")
  let pcm : Array[Int32] = []
  for i in 0..<100 {
    let angle = 2.0 * @math.PI * i.to_double() / 100.0
    pcm.push((@math.sin(angle) * 20000.0).to_int())
  }
  let smp = sb.add_sample("Hat", pcm, 44100, 60, loop_start=0, loop_end=100)
  let inst = sb.add_instrument("HatKit", [
    {
      generators: [
        @sf2.gen_range(@sf2.GEN_KEY_RANGE, 42, 46),
        @sf2.gen_range(@sf2.GEN_VEL_RANGE, 0, 127),
        @sf2.gen_val(@sf2.GEN_SAMPLE_MODES, 1),
        @sf2.gen_val(@sf2.GEN_EXCLUSIVE_CLASS, 1),
        @sf2.gen_val(@sf2.GEN_SAMPLE_ID, smp),
      ],
      modulators: [],
    },
    {
      generators: [
        @sf2.gen_range(@sf2.GEN_KEY_RANGE, 60, 72),
        @sf2.gen_range(@sf2.GEN_VEL_RANGE, 0, 127),
        @sf2.gen_val(@sf2.GEN_SAMPLE_MODES, 1),
        @sf2.gen_val(@sf2.GEN_SAMPLE_ID, smp),
      ],
      modulators: [],
    },
  ])
  sb.add_preset("Kit", 0, 0, [
    {
      generators: [
        @sf2.gen_range(@sf2.GEN_KEY_RANGE, 0, 127),
        @sf2.gen_val(@sf2.GEN_INSTRUMENT, inst),
      ],
      modulators: [],
    },
  ])
  let sf = @sf2.parse_sf2(sb.build())
  let settings : @synth.SynthSettings = {
    sample_rate: 44100,
    block_size: 64,
    maximum_polyphony: 2,
    enable_reverb_and_chorus: false,
    master_volume: 0.5,
    interpolation: Linear,
  }
  let syn = @synth.Synthesizer::new(sf, settings~)
  // Exclusive class 1: key 42 chokes key 46 immediately, keeping active voices = 1
  syn.note_on(0, 46, 100)
  inspect(syn.active_voice_count(), content="1")
  syn.note_on(0, 42, 100)
  inspect(syn.active_voice_count(), content="1")
  // Polyphony cap of 2 steals oldest/lowest-priority voice when triggering 3rd voice
  syn.note_on(0, 60, 100)
  syn.note_on(0, 64, 100)
  inspect(syn.active_voice_count(), content="2")
}

///|
test "SF2 modulator curves and real-time CC modulation" {
  inspect(@synth.sf2_concave(0.0), content="0")
  inspect(@synth.sf2_concave(1.0), content="1")
  inspect(@synth.sf2_convex(0.0), content="0")
  inspect(@synth.sf2_convex(1.0), content="1")
  inspect(@synth.sf2_concave(0.5) < 0.5, content="true")
  inspect(@synth.sf2_convex(0.5) > 0.5, content="true")

  let ch = @synth.ChannelState::new(false)
  ch.set_modulation_coarse(127)
  // Custom modulator: NoteOnVelocity (src=2) -> InitialFilterFc (dest=8), amount=-2400
  let custom_mod : @sf2.Modulator = {
    src_oper: 0x0102, // NoteOnVelocity, negative direction, linear unipolar
    dest_oper: 8,
    amount: -2400,
    amt_src_oper: 0,
    trans_oper: 0,
  }
  let offsets = @synth.evaluate_modulators([custom_mod], ch, 60, 0)
  inspect(
    (offsets.initial_filter_fc_cents - -2400.0).abs() < 1.0e-6,
    content="true",
  )
  inspect(offsets.vib_lfo_to_pitch_cents > 49.0, content="true")
}

///|
test "channel preset lookup, stereo pan energy, and interleaved PCM export" {
  let sf = build_sine_sf2()
  let settings : @synth.SynthSettings = {
    sample_rate: 44100,
    block_size: 64,
    maximum_polyphony: 16,
    enable_reverb_and_chorus: false,
    master_volume: 0.5,
    interpolation: Cubic,
  }
  let syn = @synth.Synthesizer::new(sf, settings~)
  debug_inspect(syn.channel_preset_name(0), content="Some(\"Sine Preset\")")
  // Hard-left pan via CC#10 = 0
  syn.process_midi_message(0, 0xB0, 10, 0)
  syn.note_on(0, 69, 127)
  let pcm_f32 = syn.render_interleaved_f32(512)
  inspect(pcm_f32.length(), content="1024")
  let mut left_energy = 0.0
  let mut right_energy = 0.0
  for i in 0..<512 {
    let l = pcm_f32[i * 2].to_double()
    let r = pcm_f32[i * 2 + 1].to_double()
    left_energy += l * l
    right_energy += r * r
  }
  inspect(left_energy > 0.1, content="true")
  inspect(right_energy < 1.0e-6, content="true")
  let pcm_i16 = syn.render_interleaved_i16(128)
  inspect(pcm_i16.length(), content="256")
}

///|
test "LoopUntilRelease loops while held and exits cleanly after note_off" {
  let sb = @sf2.Sf2Builder::new(bank_name="LoopRelease Bank")
  let sr = 44100
  let pcm : Array[Int32] = []
  // 0..10: attack, 10..50: loop, 50..200: post-loop release tail
  for i in 0..<200 {
    let phase = 2.0 * @math.PI * (i % 40).to_double() / 40.0
    pcm.push((@math.sin(phase) * 24000.0).to_int())
  }
  let smp = sb.add_sample(
    "LoopRelWave",
    pcm,
    sr,
    69,
    loop_start=10,
    loop_end=50,
  )
  let inst = sb.add_instrument("LoopRelInst", [
    {
      generators: [
        @sf2.gen_range(@sf2.GEN_KEY_RANGE, 0, 127),
        @sf2.gen_range(@sf2.GEN_VEL_RANGE, 0, 127),
        @sf2.gen_val(@sf2.GEN_SAMPLE_MODES, 3), // LoopUntilRelease
        @sf2.gen_val(@sf2.GEN_ATTACK_VOL_ENV, -12000),
        @sf2.gen_val(@sf2.GEN_RELEASE_VOL_ENV, 0), // 1.0 s release envelope so sample end finishes voice
        @sf2.gen_val(@sf2.GEN_SAMPLE_ID, smp),
      ],
      modulators: [],
    },
  ])
  sb.add_preset("LoopRel", 0, 0, [
    {
      generators: [
        @sf2.gen_range(@sf2.GEN_KEY_RANGE, 0, 127),
        @sf2.gen_val(@sf2.GEN_INSTRUMENT, inst),
      ],
      modulators: [],
    },
  ])
  let sf = @sf2.parse_sf2(sb.build())
  for
    mode in [@synth.InterpolationMode::Linear, @synth.InterpolationMode::Cubic] {
    let settings : @synth.SynthSettings = {
      sample_rate: sr,
      block_size: 64,
      maximum_polyphony: 8,
      enable_reverb_and_chorus: false,
      master_volume: 0.5,
      interpolation: mode,
    }
    let syn = @synth.Synthesizer::new(sf, settings~)
    syn.note_on(0, 69, 100)
    // Render 1024 frames (> 200 sample length): must stay active while looping
    let l = FixedArray::make(256, 0.0)
    let r = FixedArray::make(256, 0.0)
    for _ in 0..<4 {
      syn.render(l, r, 256)
    }
    inspect(syn.active_voice_count(), content="1")
    // Trigger note_off -> voice exits loop and finishes cleanly after post-loop tail
    syn.note_off(0, 69)
    syn.render(l, r, 256)
    inspect(syn.active_voice_count(), content="0")
  }
}

///|
test "RPN pitch bend sensitivity, AllSoundOff (CC#120), AllNotesOff (CC#123), and controllers" {
  let sf = build_sine_sf2()
  let settings : @synth.SynthSettings = {
    sample_rate: 44100,
    block_size: 64,
    maximum_polyphony: 8,
    enable_reverb_and_chorus: false,
    master_volume: 0.5,
    interpolation: Linear,
  }
  let syn = @synth.Synthesizer::new(sf, settings~)
  // RPN 0 (Pitch Bend Sensitivity) = 12 semitones: CC#101=0, CC#100=0, CC#6=12
  syn.process_midi_message(0, 0xB0, 101, 0)
  syn.process_midi_message(0, 0xB0, 100, 0)
  syn.process_midi_message(0, 0xB0, 6, 12)
  syn.process_midi_message(0, 0xE0, 127, 127)
  inspect(
    (syn.channels[0].pitch_bend_semitones() - 12.0).abs() < 0.01,
    content="true",
  )

  // Measure pitch-bent zero-crossing frequency (~2x base 441 Hz)
  syn.note_on(0, 69, 100)
  let n = 4096
  let l_up = FixedArray::make(n, 0.0)
  let r_up = FixedArray::make(n, 0.0)
  syn.render(l_up, r_up, n)
  let mut crossings_up = 0
  for i in 1..<n {
    if l_up[i - 1] <= 0.0 && l_up[i] > 0.0 {
      crossings_up += 1
    }
  }
  // 441 Hz * 2 = 882 Hz over 4096/44100 s ≈ 81.9 cycles
  inspect(crossings_up >= 78 && crossings_up <= 86, content="true")

  // Channel 1 note stays isolated from channel 0 CC#123 / CC#120
  syn.note_on(1, 69, 100)
  inspect(syn.active_voice_count(), content="2")
  // AllNotesOff (CC#123) on ch 0 releases ch 0 smoothly while ch 1 stays playing
  syn.process_midi_message(0, 0xB0, 123, 0)
  let tmp_l = FixedArray::make(1024, 0.0)
  let tmp_r = FixedArray::make(1024, 0.0)
  for _ in 0..<40 {
    syn.render(tmp_l, tmp_r, 1024)
  }
  inspect(syn.active_voice_count(), content="1")

  // AllSoundOff (CC#120) on ch 0 kills ch 0 immediately while ch 1 stays alive
  syn.note_on(0, 60, 100)
  inspect(syn.active_voice_count(), content="2")
  syn.process_midi_message(0, 0xB0, 120, 0)
  inspect(syn.active_voice_count(), content="1")

  // Exercise remaining CCs, channel pressure, note_off_all, and reset
  syn.process_midi_message(0, 0xB0, 0, 0)
  syn.process_midi_message(0, 0xB0, 11, 100)
  syn.process_midi_message(0, 0xB0, 91, 64)
  syn.process_midi_message(0, 0xB0, 93, 64)
  syn.process_midi_message(0, 0xB0, 121, 0)
  syn.process_midi_message(0, 0xD0, 64, 0)
  syn.note_on(0, 69, 0) // velocity 0 acts as note_off
  syn.note_off_all(immediate=false)
  syn.reset()
  inspect(syn.active_voice_count(), content="0")
}

///|
test "reset-all-controllers releases sustain-held voices and normalizes settings" {
  let sf = build_sine_sf2()
  let invalid : @synth.SynthSettings = {
    sample_rate: 0,
    block_size: 0,
    maximum_polyphony: 0,
    enable_reverb_and_chorus: false,
    master_volume: 0.5,
    interpolation: Linear,
  }
  let syn = @synth.Synthesizer::new(sf, settings=invalid)
  inspect(syn.sample_rate(), content="8000")
  syn.note_on(0, 69, 100)
  syn.process_midi_message(0, 0xB0, 64, 127)
  syn.note_off(0, 69)
  debug_inspect(syn.voices[0].state, content="HoldRequested")
  syn.process_midi_message(0, 0xB0, 121, 0)
  debug_inspect(syn.voices[0].state, content="Released")
}

///|
test "Reverb and Chorus wet energy tail check" {
  let sf = build_sine_sf2()
  let settings_wet : @synth.SynthSettings = {
    sample_rate: 44100,
    block_size: 64,
    maximum_polyphony: 8,
    enable_reverb_and_chorus: true,
    master_volume: 0.5,
    interpolation: Linear,
  }
  let syn_wet = @synth.Synthesizer::new(sf, settings=settings_wet)
  syn_wet.process_midi_message(0, 0xB0, 91, 127) // max reverb send
  syn_wet.process_midi_message(0, 0xB0, 93, 127) // max chorus send
  syn_wet.note_on(0, 69, 127)
  let l = FixedArray::make(2048, 0.0)
  let r = FixedArray::make(2048, 0.0)
  syn_wet.render(l, r, 2048)
  syn_wet.note_off(0, 69)
  // Wait for dry voice envelope to finish completely
  for _ in 0..<25 {
    syn_wet.render(l, r, 2048)
  }
  inspect(syn_wet.active_voice_count(), content="0")
  // Render additional frames with 0 active voices -> reverb tail must carry wet energy
  syn_wet.render(l, r, 2048)
  let mut tail_energy = 0.0
  for i in 0..<2048 {
    tail_energy += l[i] * l[i] + r[i] * r[i]
  }
  inspect(tail_energy > 1.0e-5, content="true")

  // Compare Chorus stereo spread when reverb=0 and chorus=127 on a centered mono source
  let syn_cho = @synth.Synthesizer::new(sf, settings=settings_wet)
  syn_cho.process_midi_message(0, 0xB0, 91, 0)
  syn_cho.process_midi_message(0, 0xB0, 93, 127)
  syn_cho.note_on(0, 69, 127)
  syn_cho.render(l, r, 2048)
  let mut diff_energy = 0.0
  for i in 0..<2048 {
    let d = l[i] - r[i]
    diff_energy += d * d
  }
  inspect(diff_energy > 1.0e-5, content="true")
}

///|
test "Synthesizer stereo Left/Right sample-pair rendering isolation" {
  let sb = @sf2.Sf2Builder::new(bank_name="Stereo Pair Synth Bank")
  let sr = 44100
  let pcm_l : Array[Int32] = []
  let pcm_r : Array[Int32] = []
  for i in 0..<100 {
    let phase = 2.0 * @math.PI * i.to_double() / 100.0
    pcm_l.push((@math.sin(phase) * 24000.0).to_int())
    pcm_r.push(0)
  }
  let idx_l = sb.add_sample(
    "PairL",
    pcm_l,
    sr,
    69,
    loop_start=0,
    loop_end=100,
    sample_link=1,
    sample_type=Left,
  )
  let idx_r = sb.add_sample(
    "PairR",
    pcm_r,
    sr,
    69,
    loop_start=0,
    loop_end=100,
    sample_link=0,
    sample_type=Right,
  )
  let inst = sb.add_instrument("PairInst", [
    {
      generators: [
        @sf2.gen_range(@sf2.GEN_KEY_RANGE, 0, 127),
        @sf2.gen_val(@sf2.GEN_PAN, -500),
        @sf2.gen_val(@sf2.GEN_SAMPLE_MODES, 1),
        @sf2.gen_val(@sf2.GEN_ATTACK_VOL_ENV, -12000),
        @sf2.gen_val(@sf2.GEN_SAMPLE_ID, idx_l),
      ],
      modulators: [],
    },
    {
      generators: [
        @sf2.gen_range(@sf2.GEN_KEY_RANGE, 0, 127),
        @sf2.gen_val(@sf2.GEN_PAN, 500),
        @sf2.gen_val(@sf2.GEN_SAMPLE_MODES, 1),
        @sf2.gen_val(@sf2.GEN_ATTACK_VOL_ENV, -12000),
        @sf2.gen_val(@sf2.GEN_SAMPLE_ID, idx_r),
      ],
      modulators: [],
    },
  ])
  sb.add_preset("PairPreset", 0, 0, [
    {
      generators: [
        @sf2.gen_range(@sf2.GEN_KEY_RANGE, 0, 127),
        @sf2.gen_val(@sf2.GEN_INSTRUMENT, inst),
      ],
      modulators: [],
    },
  ])
  let sf = @sf2.parse_sf2(sb.build())
  let settings : @synth.SynthSettings = {
    sample_rate: sr,
    block_size: 64,
    maximum_polyphony: 8,
    enable_reverb_and_chorus: false,
    master_volume: 0.5,
    interpolation: Linear,
  }
  let syn = @synth.Synthesizer::new(sf, settings~)
  syn.note_on(0, 69, 127)
  inspect(syn.active_voice_count(), content="2")
  let l = FixedArray::make(512, 0.0)
  let r = FixedArray::make(512, 0.0)
  syn.render(l, r, 512)
  let mut el = 0.0
  let mut er = 0.0
  for i in 0..<512 {
    el += l[i] * l[i]
    er += r[i] * r[i]
  }
  inspect(el > 0.1, content="true")
  inspect(er < 1.0e-6, content="true")
}

///|
test "biquad lowpass filter attenuation and resonance" {
  let sr = 44100
  // Unit check: high Q produces larger peak near cutoff than low Q
  let f_lowq = @synth.BiQuadFilter::new(sr)
  let f_highq = @synth.BiQuadFilter::new(sr)
  f_lowq.set_low_pass_filter(1000.0, 0.707)
  f_highq.set_low_pass_filter(1000.0, 6.0)
  let blk1 = FixedArray::make(256, 0.0)
  let blk2 = FixedArray::make(256, 0.0)
  for i in 0..<256 {
    let s = @math.sin(2.0 * @math.PI * 1000.0 * i.to_double() / sr.to_double())
    blk1[i] = s
    blk2[i] = s
  }
  f_lowq.process(blk1, 256)
  f_highq.process(blk2, 256)
  let mut e_lowq = 0.0
  let mut e_highq = 0.0
  for i in 128..<256 {
    e_lowq += blk1[i] * blk1[i]
    e_highq += blk2[i] * blk2[i]
  }
  inspect(e_highq > e_lowq * 4.0, content="true")

  // End-to-end synthesis check: high-frequency 4410 Hz tone heavily attenuated by 400 Hz cutoff
  let sb = @sf2.Sf2Builder::new()
  let cycle = 10 // 4410 Hz at 44100 Hz
  let pcm : Array[Int32] = []
  for i in 0..<cycle {
    let s = @math.sin(2.0 * @math.PI * i.to_double() / cycle.to_double())
    pcm.push((s * 24000.0).to_int())
  }
  let smp = sb.add_sample("HiTone", pcm, sr, 69, loop_start=0, loop_end=cycle)
  let inst_open = sb.add_instrument("Open", [
    {
      generators: [
        @sf2.gen_range(@sf2.GEN_KEY_RANGE, 0, 127),
        @sf2.gen_val(@sf2.GEN_SAMPLE_MODES, 1),
        @sf2.gen_val(@sf2.GEN_ATTACK_VOL_ENV, -12000),
        @sf2.gen_val(@sf2.GEN_SAMPLE_ID, smp),
      ],
      modulators: [],
    },
  ])
  let inst_filt = sb.add_instrument("Filtered", [
    {
      generators: [
        @sf2.gen_range(@sf2.GEN_KEY_RANGE, 0, 127),
        @sf2.gen_val(@sf2.GEN_SAMPLE_MODES, 1),
        @sf2.gen_val(@sf2.GEN_ATTACK_VOL_ENV, -12000),
        @sf2.gen_val(@sf2.GEN_INITIAL_FILTER_FC, 6700), // ~392 Hz
        @sf2.gen_val(@sf2.GEN_INITIAL_FILTER_Q, 80),
        @sf2.gen_val(@sf2.GEN_SAMPLE_ID, smp),
      ],
      modulators: [],
    },
  ])
  sb.add_preset("Open", 0, 0, [
    {
      generators: [@sf2.gen_val(@sf2.GEN_INSTRUMENT, inst_open)],
      modulators: [],
    },
  ])
  sb.add_preset("Filtered", 0, 1, [
    {
      generators: [@sf2.gen_val(@sf2.GEN_INSTRUMENT, inst_filt)],
      modulators: [],
    },
  ])
  let sf = @sf2.parse_sf2(sb.build())
  let settings : @synth.SynthSettings = {
    sample_rate: sr,
    block_size: 64,
    maximum_polyphony: 8,
    enable_reverb_and_chorus: false,
    master_volume: 0.5,
    interpolation: Linear,
  }
  let syn_open = @synth.Synthesizer::new(sf, settings~)
  syn_open.note_on(0, 69, 127)
  let l_open = FixedArray::make(512, 0.0)
  let r_open = FixedArray::make(512, 0.0)
  syn_open.render(l_open, r_open, 512)

  let syn_filt = @synth.Synthesizer::new(sf, settings~)
  syn_filt.process_midi_message(0, 0xC0, 1, 0)
  syn_filt.note_on(0, 69, 127)
  let l_filt = FixedArray::make(512, 0.0)
  let r_filt = FixedArray::make(512, 0.0)
  syn_filt.render(l_filt, r_filt, 512)

  let mut e_open = 0.0
  let mut e_filt = 0.0
  for i in 128..<512 {
    e_open += l_open[i] * l_open[i]
    e_filt += l_filt[i] * l_filt[i]
  }
  inspect(e_open > e_filt * 20.0, content="true")
}

///|
test "channel 9 percussion bank 128, multi-channel program change, and NoLoop" {
  let sr = 44100
  let sb = @sf2.Sf2Builder::new()
  let make_sine = fn(period : Int32, cycles : Int32) -> Array[Int32] {
    let out : Array[Int32] = []
    for _c in 0..<cycles {
      for i in 0..<period {
        let s = @math.sin(2.0 * @math.PI * i.to_double() / period.to_double())
        out.push((s * 22000.0).to_int())
      }
    }
    out
  }
  // Looped 441 Hz vs looped 882 Hz vs short 400-sample NoLoop drum hit
  let smp_low = sb.add_sample(
    "Low",
    make_sine(100, 1),
    sr,
    69,
    loop_start=0,
    loop_end=100,
  )
  let smp_hi = sb.add_sample(
    "High",
    make_sine(50, 1),
    sr,
    69,
    loop_start=0,
    loop_end=50,
  )
  let smp_drum = sb.add_sample(
    "Drum",
    make_sine(40, 8),
    sr,
    69,
    loop_start=0,
    loop_end=0,
  )
  let inst_low = sb.add_instrument("LowI", [
    {
      generators: [
        @sf2.gen_range(@sf2.GEN_KEY_RANGE, 0, 127),
        @sf2.gen_val(@sf2.GEN_SAMPLE_MODES, 1),
        @sf2.gen_val(@sf2.GEN_ATTACK_VOL_ENV, -12000),
        @sf2.gen_val(@sf2.GEN_SAMPLE_ID, smp_low),
      ],
      modulators: [],
    },
  ])
  let inst_hi = sb.add_instrument("HiI", [
    {
      generators: [
        @sf2.gen_range(@sf2.GEN_KEY_RANGE, 0, 127),
        @sf2.gen_val(@sf2.GEN_SAMPLE_MODES, 1),
        @sf2.gen_val(@sf2.GEN_ATTACK_VOL_ENV, -12000),
        @sf2.gen_val(@sf2.GEN_SAMPLE_ID, smp_hi),
      ],
      modulators: [],
    },
  ])
  let inst_drum = sb.add_instrument("DrumI", [
    {
      generators: [
        @sf2.gen_range(@sf2.GEN_KEY_RANGE, 0, 127),
        @sf2.gen_val(@sf2.GEN_SAMPLE_MODES, 0), // NoLoop
        @sf2.gen_val(@sf2.GEN_ATTACK_VOL_ENV, -12000),
        @sf2.gen_val(@sf2.GEN_SAMPLE_ID, smp_drum),
      ],
      modulators: [],
    },
  ])
  sb.add_preset("Bass", 0, 0, [
    {
      generators: [@sf2.gen_val(@sf2.GEN_INSTRUMENT, inst_low)],
      modulators: [],
    },
  ])
  sb.add_preset("Lead", 0, 5, [
    {
      generators: [@sf2.gen_val(@sf2.GEN_INSTRUMENT, inst_hi)],
      modulators: [],
    },
  ])
  sb.add_preset("DrumKit", 128, 0, [
    {
      generators: [@sf2.gen_val(@sf2.GEN_INSTRUMENT, inst_drum)],
      modulators: [],
    },
  ])
  let sf = @sf2.parse_sf2(sb.build())
  let settings : @synth.SynthSettings = {
    sample_rate: sr,
    block_size: 64,
    maximum_polyphony: 16,
    enable_reverb_and_chorus: false,
    master_volume: 0.5,
    interpolation: Linear,
  }
  let syn = @synth.Synthesizer::new(sf, settings~)
  assert_eq(syn.channel_preset_name(0), Some("Bass"))
  assert_eq(syn.channel_preset_name(9), Some("DrumKit"))
  // Bank select 0 on percussion channel 9 must keep bank 128
  syn.process_midi_message(9, 0xB0, 0, 0)
  assert_eq(syn.channel_preset_name(9), Some("DrumKit"))
  // Channel 1 switches to patch 5 ("Lead")
  syn.process_midi_message(1, 0xC0, 5, 0)
  assert_eq(syn.channel_preset_name(1), Some("Lead"))

  // Play NoLoop drum on channel 9 (320 samples @ 44100 Hz); should self-terminate after <= 512 samples
  syn.note_on(9, 69, 127)
  inspect(syn.active_voice_count(), content="1")
  let dl = FixedArray::make(512, 0.0)
  let dr = FixedArray::make(512, 0.0)
  syn.render(dl, dr, 512)
  inspect(syn.active_voice_count(), content="0")

  // Compare zero-crossing rate between Ch0 (patch 0, 441 Hz) and Ch1 (patch 5, 882 Hz)
  syn.note_on(0, 69, 127)
  let l0 = FixedArray::make(2048, 0.0)
  let r0 = FixedArray::make(2048, 0.0)
  syn.render(l0, r0, 2048)
  syn.note_off_all(immediate=true)
  syn.note_on(1, 69, 127)
  let l1 = FixedArray::make(2048, 0.0)
  let r1 = FixedArray::make(2048, 0.0)
  syn.render(l1, r1, 2048)
  let mut z0 = 0
  let mut z1 = 0
  for i in 1..<2048 {
    if l0[i - 1] < 0.0 && l0[i] >= 0.0 {
      z0 += 1
    }
    if l1[i - 1] < 0.0 && l1[i] >= 0.0 {
      z1 += 1
    }
  }
  inspect(z1 >= z0 * 2 - 2 && z1 <= z0 * 2 + 2, content="true")
}

///|
test "lfo, modulation envelope, keynum override, and cc1/cc7 modulators" {
  let sr = 44100
  // 1) Lfo delay and triangle sweep
  let lfo = @synth.Lfo::new(sr)
  lfo.start(0.01, 10.0) // 10 ms delay, 10 Hz (period 4410 samples)
  lfo.process(220) // ~5 ms (< 10 ms)
  inspect(lfo.value() == 0.0, content="true")
  lfo.process(1103 + 221) // ~25 ms past delay -> quarter period -> near +1.0
  inspect(lfo.value() > 0.9, content="true")
  lfo.process(2205) // half period later -> near -1.0
  inspect(lfo.value() < -0.9, content="true")

  // 2) ModulationEnvelope stages including linear Release slope
  let menv = @synth.ModulationEnvelope::new(sr)
  menv.start(0.0, 0.01, 0.01, 0.02, 0.5, 0.05)
  inspect(menv.process(220), content="true")
  assert_eq(menv.stage, Attack)
  inspect(menv.process(300), content="true")
  assert_eq(menv.stage, Hold)
  inspect(menv.process(600), content="true")
  assert_eq(menv.stage, Decay)
  inspect(menv.process(1000), content="true")
  assert_eq(menv.stage, Sustain)
  menv.release()
  inspect(menv.process(441), content="true") // mid-release
  assert_eq(menv.stage, Release)
  inspect(menv.value() > 0.0 && menv.value() < 0.5, content="true")
  inspect(menv.process(3000), content="false")
  assert_eq(menv.stage, Finished)

  // 3) GEN_KEYNUM pitch override + CC#1 vibrato modulator + CC#7 channel volume
  let sb = @sf2.Sf2Builder::new()
  let cycle = 100 // 441 Hz @ root 69
  let pcm : Array[Int32] = []
  for i in 0..<cycle {
    let s = @math.sin(2.0 * @math.PI * i.to_double() / cycle.to_double())
    pcm.push((s * 24000.0).to_int())
  }
  let smp = sb.add_sample("Tone", pcm, sr, 69, loop_start=0, loop_end=cycle)
  // Custom modulator: CC#1 (0x81, linear positive unipolar) -> modLfoToPitch (+600 cents), filterQ (+120 cb), reverbSend (+300), chorusSend (+300)
  let mods : Array[@sf2.Modulator] = [
    {
      src_oper: 0x0081,
      dest_oper: 5,
      amount: 600,
      amt_src_oper: 0,
      trans_oper: 0,
    },
    {
      src_oper: 0x0081,
      dest_oper: 9,
      amount: 120,
      amt_src_oper: 0,
      trans_oper: 0,
    },
    {
      src_oper: 0x0081,
      dest_oper: 16,
      amount: 300,
      amt_src_oper: 0,
      trans_oper: 0,
    },
    {
      src_oper: 0x0081,
      dest_oper: 15,
      amount: 300,
      amt_src_oper: 0,
      trans_oper: 0,
    },
  ]
  let inst = sb.add_instrument("ModInst", [
    {
      generators: [
        @sf2.gen_range(@sf2.GEN_KEY_RANGE, 0, 127),
        @sf2.gen_val(@sf2.GEN_KEYNUM, 81), // forces +1 octave (882 Hz) regardless of played key
        @sf2.gen_val(@sf2.GEN_SAMPLE_MODES, 1),
        @sf2.gen_val(@sf2.GEN_ATTACK_VOL_ENV, -12000),
        @sf2.gen_val(@sf2.GEN_RELEASE_VOL_ENV, -12000),
        @sf2.gen_val(@sf2.GEN_INITIAL_FILTER_FC, 9000), // active filter (~1480 Hz)
        @sf2.gen_val(@sf2.GEN_FREQ_MOD_LFO, 0), // 8.176 Hz
        @sf2.gen_val(@sf2.GEN_DELAY_MOD_LFO, -12000),
        @sf2.gen_val(@sf2.GEN_SAMPLE_ID, smp),
      ],
      modulators: mods,
    },
  ])
  sb.add_preset("ModPreset", 0, 0, [
    { generators: [@sf2.gen_val(@sf2.GEN_INSTRUMENT, inst)], modulators: [], },
  ])
  let sf = @sf2.parse_sf2(sb.build())
  let settings : @synth.SynthSettings = {
    sample_rate: sr,
    block_size: 64,
    maximum_polyphony: 8,
    enable_reverb_and_chorus: true,
    master_volume: 0.5,
    interpolation: Linear,
  }
  let syn = @synth.Synthesizer::new(sf, settings~)
  syn.process_midi_message(0, 0xB0, 1, 127) // max CC#1 modulation wheel
  syn.note_on(0, 57, 127) // MIDI key 57, overridden to keynum 81 (882 Hz)
  let l_loud = FixedArray::make(2048, 0.0)
  let r_loud = FixedArray::make(2048, 0.0)
  syn.render(l_loud, r_loud, 2048)
  let mut z_oct = 0
  let mut e_loud = 0.0
  for i in 1..<2048 {
    e_loud += l_loud[i] * l_loud[i]
    if l_loud[i - 1] < 0.0 && l_loud[i] >= 0.0 {
      z_oct += 1
    }
  }
  // MIDI key 57 would be ~10 cycles; keynum 81 (882 Hz) + upward first half of 8.176 Hz LFO vibrato produces ~50 cycles
  inspect(z_oct >= 46 && z_oct <= 54, content="true")
  // Lower channel volume CC#7 = 50 (half of default 100 -> ~(50/100)^4 = 1/16 steady-state dry+wet energy)
  syn.process_midi_message(0, 0xB0, 7, 50)
  let warm_l = FixedArray::make(4096, 0.0)
  let warm_r = FixedArray::make(4096, 0.0)
  syn.render(warm_l, warm_r, 4096)
  let l_quiet = FixedArray::make(2048, 0.0)
  let r_quiet = FixedArray::make(2048, 0.0)
  syn.render(l_quiet, r_quiet, 2048)
  let mut e_quiet = 0.0
  for i in 0..<2048 {
    e_quiet += l_quiet[i] * l_quiet[i]
  }
  inspect(e_quiet > 0.0 && e_quiet < e_loud * 0.4, content="true")
  // note_off with original MIDI key 57 still ends the note cleanly (while reverb wet tail persists)
  syn.note_off(0, 57)
  let tail_l = FixedArray::make(512, 0.0)
  let tail_r = FixedArray::make(512, 0.0)
  syn.render(tail_l, tail_r, 512)
  inspect(syn.active_voice_count(), content="0")
}

///|
test "24-bit sm24 sample playback in synthesizer" {
  let sr = 44100
  let sb = @sf2.Sf2Builder::new()
  // All upper 16 bits are 0; signal lives purely in the low 8 bits (+/-127 out of 2^23)
  let pcm24 = [0, 127, 127, 127, 0, -127, -127, -127]
  let smp = sb.add_sample_24bit("Sm24", pcm24, sr, 69, loop_start=0, loop_end=8)
  let inst = sb.add_instrument("HiRes", [
    {
      generators: [
        @sf2.gen_range(@sf2.GEN_KEY_RANGE, 0, 127),
        @sf2.gen_val(@sf2.GEN_SAMPLE_MODES, 1),
        @sf2.gen_val(@sf2.GEN_ATTACK_VOL_ENV, -12000),
        @sf2.gen_val(@sf2.GEN_SAMPLE_ID, smp),
      ],
      modulators: [],
    },
  ])
  sb.add_preset("HiRes", 0, 0, [
    { generators: [@sf2.gen_val(@sf2.GEN_INSTRUMENT, inst)], modulators: [], },
  ])
  let sf = @sf2.parse_sf2(sb.build())
  let settings : @synth.SynthSettings = {
    sample_rate: sr,
    block_size: 64,
    maximum_polyphony: 4,
    enable_reverb_and_chorus: false,
    master_volume: 1.0,
    interpolation: Linear,
  }
  let syn = @synth.Synthesizer::new(sf, settings~)
  syn.note_on(0, 69, 127)
  let l = FixedArray::make(256, 0.0)
  let r = FixedArray::make(256, 0.0)
  syn.render(l, r, 256)
  let mut max_abs = 0.0
  for i in 0..<256 {
    let a = l[i].abs()
    if a > max_abs {
      max_abs = a
    }
  }
  // 127 / 8388608 * (100*128/16383)^2 ~= 9.2e-6 (would be 0.0 without sm24)
  inspect(max_abs > 1.0e-6 && max_abs < 1.0e-4, content="true")
}

///|
fn build_cosine_sf2(
  delay_vol_env~ : Int32 = -12000,
) -> @sf2.SoundFont raise @sf2.Sf2Error {
  let builder = @sf2.Sf2Builder::new(bank_name="Cosine Onset Bank")
  let sr = 44100
  let cycle_len = 100
  let pcm : Array[Int32] = []
  for i in 0..<cycle_len {
    let angle = 2.0 * @math.PI * i.to_double() / cycle_len.to_double()
    pcm.push((@math.cos(angle) * 28000.0).to_int())
  }
  let smp = builder.add_sample(
    "Cos441",
    pcm,
    sr,
    69,
    loop_start=0,
    loop_end=cycle_len,
  )
  let inst_idx = builder.add_instrument("CosLead", [
    {
      generators: [
        @sf2.gen_range(@sf2.GEN_KEY_RANGE, 0, 127),
        @sf2.gen_range(@sf2.GEN_VEL_RANGE, 0, 127),
        @sf2.gen_val(@sf2.GEN_SAMPLE_MODES, 1),
        @sf2.gen_val(@sf2.GEN_DELAY_VOL_ENV, delay_vol_env),
        @sf2.gen_val(@sf2.GEN_ATTACK_VOL_ENV, -12000),
        @sf2.gen_val(@sf2.GEN_RELEASE_VOL_ENV, -2400),
        @sf2.gen_val(@sf2.GEN_INITIAL_FILTER_FC, 9600),
        @sf2.gen_val(@sf2.GEN_INITIAL_FILTER_Q, 40),
        @sf2.gen_val(@sf2.GEN_MOD_ENV_TO_FILTER_FC, 1200),
        @sf2.gen_val(@sf2.GEN_MOD_LFO_TO_PITCH, 50),
        @sf2.gen_val(@sf2.GEN_DELAY_MOD_LFO, -12000),
        @sf2.gen_val(@sf2.GEN_FREQ_MOD_LFO, 0),
        @sf2.gen_val(@sf2.GEN_REVERB_EFFECTS_SEND, 250),
        @sf2.gen_val(@sf2.GEN_CHORUS_EFFECTS_SEND, 200),
        @sf2.gen_val(@sf2.GEN_SAMPLE_ID, smp),
      ],
      modulators: [],
    },
  ])
  builder.add_preset("Cos Preset", 0, 0, [
    {
      generators: [
        @sf2.gen_range(@sf2.GEN_KEY_RANGE, 0, 127),
        @sf2.gen_val(@sf2.GEN_INSTRUMENT, inst_idx),
      ],
      modulators: [],
    },
  ])
  @sf2.parse_sf2(builder.build())
}

///|
fn find_first_nonzero(
  left : FixedArray[Double],
  right : FixedArray[Double],
  n : Int32,
) -> Int32 {
  for i in 0..<n {
    if left[i].abs() > 1.0e-12 || right[i].abs() > 1.0e-12 {
      return i
    }
  }
  -1
}

///|
test "zero lookahead lag: render(17) -> note_on -> render(20) starts at sample 0" {
  let sf = build_cosine_sf2()
  for enable_fx in [false, true] {
    let settings : @synth.SynthSettings = {
      sample_rate: 44100,
      block_size: 64,
      maximum_polyphony: 8,
      enable_reverb_and_chorus: enable_fx,
      master_volume: 0.5,
      interpolation: Cubic,
    }
    let syn = @synth.Synthesizer::new(sf, settings~)

    // Render 17 frames (< block_size = 64) of silence
    let pre_l = FixedArray::make(17, 0.0)
    let pre_r = FixedArray::make(17, 0.0)
    syn.render(pre_l, pre_r, 17)
    inspect(find_first_nonzero(pre_l, pre_r, 17), content="-1")

    // Trigger note_on between sub-block slices, then render 20 frames
    syn.note_on(0, 69, 127)
    let post_l = FixedArray::make(20, 0.0)
    let post_r = FixedArray::make(20, 0.0)
    syn.render(post_l, post_r, 20)
    // Must produce non-zero audio immediately at sample 0 (NOT delayed to sample 64)
    inspect(find_first_nonzero(post_l, post_r, 20), content="0")

    // Trigger immediate AllSoundOff (CC#120) after another 17 frames -> immediate silence at sample 0
    syn.render(pre_l, pre_r, 17)
    syn.process_midi_message(0, 0xB0, 120, 0)
    if !enable_fx {
      let off_l = FixedArray::make(20, 0.0)
      let off_r = FixedArray::make(20, 0.0)
      syn.render(off_l, off_r, 20)
      inspect(find_first_nonzero(off_l, off_r, 20), content="-1")
    }
  }
}

///|
test "chunk-size and block-size invariant onset timing and waveform energy" {
  // Test both immediate onset (-12000) and delayed onset (-7973 = 10ms = 441 samples @ 44100 Hz)
  for delay_tc in [-12000, -7973] {
    let sf = build_cosine_sf2(delay_vol_env=delay_tc)
    let total = 1024
    let render_with = fn(
      block_size : Int32,
      chunk_size : Int32,
    ) -> (FixedArray[Double], FixedArray[Double]) {
      let settings : @synth.SynthSettings = {
        sample_rate: 44100,
        block_size,
        maximum_polyphony: 8,
        enable_reverb_and_chorus: true,
        master_volume: 0.5,
        interpolation: Cubic,
      }
      let syn = @synth.Synthesizer::new(sf, settings~)
      syn.note_on(0, 69, 110)
      let out_l = FixedArray::make(total, 0.0)
      let out_r = FixedArray::make(total, 0.0)
      let tmp_l = FixedArray::make(chunk_size, 0.0)
      let tmp_r = FixedArray::make(chunk_size, 0.0)
      let mut wrote = 0
      while wrote < total {
        let remain = total - wrote
        let step = if remain < chunk_size { remain } else { chunk_size }
        syn.render(tmp_l, tmp_r, step)
        for i in 0..<step {
          out_l[wrote + i] = tmp_l[i]
          out_r[wrote + i] = tmp_r[i]
        }
        wrote += step
      }
      (out_l, out_r)
    }

    let (ref_l, ref_r) = render_with(64, total)
    let ref_onset = find_first_nonzero(ref_l, ref_r, total)
    if delay_tc == -12000 {
      inspect(ref_onset, content="0")
    } else {
      inspect(ref_onset, content="440")
    }
    let mut ref_energy = 0.0
    for i in 0..<total {
      ref_energy += ref_l[i] * ref_l[i] + ref_r[i] * ref_r[i]
    }
    inspect(ref_energy > 0.1, content="true")

    for bs in [16, 64, 256] {
      for cs in [1, 17, 64, 250, total] {
        let (l, r) = render_with(bs, cs)
        let onset = find_first_nonzero(l, r, total)
        assert_eq(onset, ref_onset)
        let mut energy = 0.0
        let mut max_diff = 0.0
        for i in 0..<total {
          energy += l[i] * l[i] + r[i] * r[i]
          let dl = (l[i] - ref_l[i]).abs()
          let dr = (r[i] - ref_r[i]).abs()
          if dl > max_diff {
            max_diff = dl
          }
          if dr > max_diff {
            max_diff = dr
          }
        }
        assert_true((energy - ref_energy).abs() < 1.0e-12)
        assert_true(max_diff < 1.0e-12)
      }
    }
  }
}

///|
test "DSP components handle arbitrary count 1..250 without corruption" {
  let sr = 44100
  let total = 250

  // Reverb with small internal block_size=16 called with count=1, 17, 64, 250
  let run_reverb = fn(step : Int32) -> FixedArray[Double] {
    let rev = @synth.Reverb::new(sr, 16)
    let out = FixedArray::make(total, 0.0)
    let in_l = FixedArray::make(step, 0.0)
    let in_r = FixedArray::make(step, 0.0)
    let out_l = FixedArray::make(step, 0.0)
    let out_r = FixedArray::make(step, 0.0)
    let mut pos = 0
    while pos < total {
      let n = if total - pos < step { total - pos } else { step }
      for i in 0..<n {
        let s = @math.sin(2.0 * @math.PI * (pos + i).to_double() / 50.0)
        in_l[i] = s
        in_r[i] = s * 0.5
      }
      rev.process(in_l, in_r, out_l, out_r, n)
      for i in 0..<n {
        out[pos + i] = out_l[i]
      }
      pos += n
    }
    out
  }
  let rev_ref = run_reverb(250)
  for step in [1, 17, 64] {
    let rev_s = run_reverb(step)
    for i in 0..<total {
      assert_true((rev_s[i] - rev_ref[i]).abs() < 1.0e-12)
    }
  }

  // Chorus with count=1, 17, 64, 250
  let run_chorus = fn(step : Int32) -> FixedArray[Double] {
    let cho = @synth.Chorus::new(sr)
    let out = FixedArray::make(total, 0.0)
    let in_l = FixedArray::make(step, 0.0)
    let in_r = FixedArray::make(step, 0.0)
    let out_l = FixedArray::make(step, 0.0)
    let out_r = FixedArray::make(step, 0.0)
    let mut pos = 0
    while pos < total {
      let n = if total - pos < step { total - pos } else { step }
      for i in 0..<n {
        let s = @math.cos(2.0 * @math.PI * (pos + i).to_double() / 40.0)
        in_l[i] = s
        in_r[i] = s
      }
      cho.process(in_l, in_r, out_l, out_r, n)
      for i in 0..<n {
        out[pos + i] = out_l[i]
      }
      pos += n
    }
    out
  }
  let cho_ref = run_chorus(250)
  for step in [1, 17, 64] {
    let cho_s = run_chorus(step)
    for i in 0..<total {
      assert_true((cho_s[i] - cho_ref[i]).abs() < 1.0e-12)
    }
  }

  // BiQuadFilter with count=1, 17, 64, 250
  let run_biquad = fn(step : Int32) -> FixedArray[Double] {
    let flt = @synth.BiQuadFilter::new(sr)
    flt.set_low_pass_filter(1200.0, 2.0)
    let out = FixedArray::make(total, 0.0)
    let blk = FixedArray::make(step, 0.0)
    let mut pos = 0
    while pos < total {
      let n = if total - pos < step { total - pos } else { step }
      for i in 0..<n {
        blk[i] = @math.sin(2.0 * @math.PI * (pos + i).to_double() / 20.0)
      }
      flt.process(blk, n)
      for i in 0..<n {
        out[pos + i] = blk[i]
      }
      pos += n
    }
    out
  }
  let flt_ref = run_biquad(250)
  for step in [1, 17, 64] {
    let flt_s = run_biquad(step)
    for i in 0..<total {
      assert_true((flt_s[i] - flt_ref[i]).abs() < 1.0e-12)
    }
  }

  // Voice::process with block_size=16 called directly with count=1, 17, 64, 250
  let sf = build_cosine_sf2()
  let ch = @synth.ChannelState::new(false)
  let region = sf.resolve_preset_regions(sf.presets[0])[0]
  let run_voice = fn(step : Int32) -> FixedArray[Double] {
    let v = @synth.Voice::new(sr, 16)
    v.start(sf.samples, sf.sample_headers, region, 0, 69, 100)
    let out = FixedArray::make(total, 0.0)
    let dl = FixedArray::make(step, 0.0)
    let dr = FixedArray::make(step, 0.0)
    let rl = FixedArray::make(step, 0.0)
    let rr = FixedArray::make(step, 0.0)
    let cl = FixedArray::make(step, 0.0)
    let cr = FixedArray::make(step, 0.0)
    let mut pos = 0
    while pos < total {
      let n = if total - pos < step { total - pos } else { step }
      for i in 0..<n {
        dl[i] = 0.0
        dr[i] = 0.0
        rl[i] = 0.0
        rr[i] = 0.0
        cl[i] = 0.0
        cr[i] = 0.0
      }
      ignore(
        v.process(
          sf.samples,
          ch,
          dl,
          dr,
          rl,
          rr,
          cl,
          cr,
          n,
          true,
          interpolation=Cubic,
        ),
      )
      for i in 0..<n {
        out[pos + i] = dl[i]
      }
      pos += n
    }
    out
  }
  let v_ref = run_voice(250)
  for step in [1, 17, 64] {
    let v_s = run_voice(step)
    for i in 0..<total {
      assert_true((v_s[i] - v_ref[i]).abs() < 1.0e-12)
    }
  }
}
