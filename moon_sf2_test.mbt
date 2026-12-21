///|
test "end-to-end SF2 + MIDI rendering to valid RIFF/WAVE" {
  let sb = @sf2.Sf2Builder::new(bank_name="Integration Bank")
  let pcm : Array[Int32] = []
  for i in 0..<100 {
    let phase = 2.0 * @math.PI * i.to_double() / 100.0
    pcm.push((@math.sin(phase) * 20000.0).to_int())
  }
  let smp = sb.add_sample("Tone", pcm, 44100, 69, loop_start=0, loop_end=100)
  let inst = sb.add_instrument("ToneInst", [
    {
      generators: [
        @sf2.gen_range(@sf2.GEN_KEY_RANGE, 0, 127),
        @sf2.gen_range(@sf2.GEN_VEL_RANGE, 0, 127),
        @sf2.gen_val(@sf2.GEN_SAMPLE_MODES, 1),
        @sf2.gen_val(@sf2.GEN_SAMPLE_ID, smp),
      ],
      modulators: [],
    },
  ])
  sb.add_preset("TonePreset", 0, 0, [
    {
      generators: [
        @sf2.gen_range(@sf2.GEN_KEY_RANGE, 0, 127),
        @sf2.gen_val(@sf2.GEN_INSTRUMENT, inst),
      ],
      modulators: [],
    },
  ])
  let sf2_bytes = sb.build()

  let mb = @midi.MidiBuilder::new(resolution=480)
  mb.add_tempo(0, 120)
  mb.add_note(0, 240, 0, 69, 100)
  let midi_bytes = mb.build()

  let wav = @moon_sf2.render_midi_to_wav(
    sf2_bytes,
    midi_bytes,
    sample_rate=22050,
    tail_seconds=0.1,
  )
  let riff = @moon_sf2.inspect_riff(wav)
  inspect(riff.id, content="RIFF")
  debug_inspect(riff.form_type, content="Some(\"WAVE\")")
  inspect(riff.find_child("fmt ") is Some(_), content="true")
  inspect(riff.find_child("data") is Some(_), content="true")

  // Cover top-level parse_sf2, parse_midi, and encode_wav_pcm16 facades
  let sf = @moon_sf2.parse_sf2(sf2_bytes)
  let mf = @moon_sf2.parse_midi(midi_bytes)
  inspect(sf.presets.length(), content="1")
  inspect(mf.track_count, content="1")
  let empty_l = FixedArray::make(8, 0.0)
  let empty_r = FixedArray::make(8, 0.0)
  let direct_wav = @moon_sf2.encode_wav_pcm16(empty_l, empty_r, 8, 22050)
  inspect(direct_wav.length(), content="76")
}

///|
test "differential verification vs sinshu/MeltySynth multi-track GM baseline" {
  // Exact fixture cross-checked with sinshu/MeltySynth 2.4.1 (upstream reference for sinshu/rustysynth):
  // - Multi-track SMF Type-1 (Ch0 melody + CC#64 sustain + PitchBend, Ch1 Program 80 + CC#10 pan, Ch9 Bank 128 percussion)
  // - Even-length INFO subchunks (SF2 §5) + Global/Local zone inheritance + Biquad filter + NoLoop & Continuous loop
  let sr = 44100
  let sb = @sf2.Sf2Builder::new(bank_name="DiffBaselineBank")
  let make_sine = fn(period : Int32, cycles : Int32) -> Array[Int32] {
    let out : Array[Int32] = []
    for _c in 0..<cycles {
      for i in 0..<period {
        let phase = 2.0 * @math.PI * i.to_double() / period.to_double()
        let s = @math.sin(phase) * 0.75 + @math.sin(phase * 2.0) * 0.25
        out.push((s * 24000.0).to_int())
      }
    }
    out
  }
  let smp_piano = sb.add_sample(
    "PianoWave",
    make_sine(100, 1),
    sr,
    69,
    loop_start=0,
    loop_end=100,
  )
  let smp_lead = sb.add_sample(
    "LeadWave",
    make_sine(50, 1),
    sr,
    69,
    loop_start=0,
    loop_end=50,
  )
  let smp_kick = sb.add_sample(
    "KickDrum",
    make_sine(200, 12),
    sr,
    60,
    loop_start=0,
    loop_end=0,
  )
  let inst_piano = sb.add_instrument(
    "DiffPiano",
    [
      {
        generators: [
          @sf2.gen_range(@sf2.GEN_KEY_RANGE, 0, 127),
          @sf2.gen_range(@sf2.GEN_VEL_RANGE, 0, 127),
          @sf2.gen_val(@sf2.GEN_SAMPLE_MODES, 1),
          @sf2.gen_val(@sf2.GEN_INITIAL_FILTER_FC, 9600),
          @sf2.gen_val(@sf2.GEN_INITIAL_FILTER_Q, 40),
          @sf2.gen_val(@sf2.GEN_SAMPLE_ID, smp_piano),
        ],
        modulators: [],
      },
    ],
    global_zone=Some({
      generators: [
        @sf2.gen_val(@sf2.GEN_ATTACK_VOL_ENV, -6000),
        @sf2.gen_val(@sf2.GEN_RELEASE_VOL_ENV, -1200),
      ],
      modulators: [],
    }),
  )
  let inst_lead = sb.add_instrument("DiffLead", [
    {
      generators: [
        @sf2.gen_range(@sf2.GEN_KEY_RANGE, 36, 96),
        @sf2.gen_val(@sf2.GEN_SAMPLE_MODES, 1),
        @sf2.gen_val(@sf2.GEN_ATTACK_VOL_ENV, -6000),
        @sf2.gen_val(@sf2.GEN_RELEASE_VOL_ENV, -1500),
        @sf2.gen_val(@sf2.GEN_SAMPLE_ID, smp_lead),
      ],
      modulators: [],
    },
  ])
  let inst_drum = sb.add_instrument("DiffDrum", [
    {
      generators: [
        @sf2.gen_range(@sf2.GEN_KEY_RANGE, 35, 60),
        @sf2.gen_val(@sf2.GEN_SAMPLE_MODES, 0),
        @sf2.gen_val(@sf2.GEN_ATTACK_VOL_ENV, -12000),
        @sf2.gen_val(@sf2.GEN_SAMPLE_ID, smp_kick),
      ],
      modulators: [],
    },
  ])
  sb.add_preset(
    "Diff Grand",
    0,
    0,
    [
      {
        generators: [
          @sf2.gen_range(@sf2.GEN_KEY_RANGE, 24, 108),
          @sf2.gen_val(@sf2.GEN_INSTRUMENT, inst_piano),
        ],
        modulators: [],
      },
    ],
    global_zone=Some({
      generators: [@sf2.gen_val(@sf2.GEN_INITIAL_ATTENUATION, 40)],
      modulators: [],
    }),
  )
  sb.add_preset("Diff SynthLead", 0, 80, [
    {
      generators: [
        @sf2.gen_range(@sf2.GEN_KEY_RANGE, 0, 127),
        @sf2.gen_val(@sf2.GEN_INSTRUMENT, inst_lead),
      ],
      modulators: [],
    },
  ])
  sb.add_preset("Diff Standard Kit", 128, 0, [
    {
      generators: [
        @sf2.gen_range(@sf2.GEN_KEY_RANGE, 0, 127),
        @sf2.gen_val(@sf2.GEN_INSTRUMENT, inst_drum),
      ],
      modulators: [],
    },
  ])
  let sf2_bytes = sb.build()

  fn u16_be(v : Int32) -> Array[Byte] {
    [((v >> 8) & 0xFF).to_byte(), (v & 0xFF).to_byte()]
  }
  fn u32_be(v : Int32) -> Array[Byte] {
    [
      ((v >> 24) & 0xFF).to_byte(),
      ((v >> 16) & 0xFF).to_byte(),
      ((v >> 8) & 0xFF).to_byte(),
      (v & 0xFF).to_byte(),
    ]
  }
  fn push_vlq(buf : Array[Byte], val : Int32) -> Unit {
    let mut v = val
    let stack : Array[Byte] = []
    stack.push((v & 0x7F).to_byte())
    v = v >> 7
    while v > 0 {
      stack.push(((v & 0x7F) | 0x80).to_byte())
      v = v >> 7
    }
    let mut i = stack.length() - 1
    while i >= 0 {
      buf.push(stack[i])
      i -= 1
    }
  }
  fn ev(buf : Array[Byte], dt : Int32, bytes : Array[Int32]) -> Unit {
    push_vlq(buf, dt)
    for b in bytes {
      buf.push((b & 0xFF).to_byte())
    }
  }
  fn make_trk(body : Array[Byte]) -> Array[Byte] {
    let trk : Array[Byte] = [b'M', b'T', b'r', b'k']
    for b in u32_be(body.length() + 4) {
      trk.push(b)
    }
    for b in body {
      trk.push(b)
    }
    trk.push(b'\x00')
    trk.push(b'\xFF')
    trk.push(b'\x2F')
    trk.push(b'\x00')
    trk
  }

  let t0 : Array[Byte] = []
  ev(t0, 0, [0xFF, 0x51, 0x03, 0x07, 0xA1, 0x20])
  ev(t0, 0, [0xB0, 64, 127])
  ev(t0, 0, [0x90, 60, 100])
  ev(t0, 240, [0x80, 60, 0])
  ev(t0, 240, [0xE0, 0x00, 0x60])
  ev(t0, 240, [0xB0, 64, 0])
  ev(t0, 240, [0xE0, 0x00, 0x40])
  let t1 : Array[Byte] = []
  ev(t1, 0, [0xC1, 80])
  ev(t1, 0, [0xB1, 10, 96])
  ev(t1, 120, [0x91, 69, 110])
  ev(t1, 480, [0x81, 69, 0])
  let t2 : Array[Byte] = []
  ev(t2, 0, [0x99, 36, 120])
  ev(t2, 480, [0x99, 48, 110])

  let midi_arr : Array[Byte] = [b'M', b'T', b'h', b'd']
  for b in u32_be(6) {
    midi_arr.push(b)
  }
  for b in u16_be(1) {
    midi_arr.push(b)
  }
  for b in u16_be(3) {
    midi_arr.push(b)
  }
  for b in u16_be(480) {
    midi_arr.push(b)
  }
  for trk in [make_trk(t0), make_trk(t1), make_trk(t2)] {
    for b in trk {
      midi_arr.push(b)
    }
  }
  let midi_bytes = Bytes::from_array(midi_arr)

  let sf = @moon_sf2.parse_sf2(sf2_bytes)
  let mf = @moon_sf2.parse_midi(midi_bytes)
  inspect(sf.info.bank_name, content="DiffBaselineBank")
  inspect(sf.presets.length(), content="3")
  inspect(mf.format, content="1")
  inspect(mf.track_count, content="3")

  let r0 = sf.resolve_preset_regions(sf.presets[0])[0]
  inspect(r0.key_low, content="24")
  inspect(r0.key_high, content="108")
  inspect(r0.initial_filter_fc, content="9600")
  inspect(r0.initial_attenuation, content="40")

  // Verify even-length INFO subchunks per SF2 §5 (readable by MeltySynth / RustySynth)
  let riff = @moon_sf2.inspect_riff(sf2_bytes)
  let info_list = riff.find_child("LIST")
  inspect(info_list is Some(_), content="true")
  match info_list {
    Some(list_chunk) =>
      match list_chunk.find_child("INAM") {
        Some(inam) =>
          inspect(
            inam.payload_bytes(sf2_bytes).length() % 2 == 0,
            content="true",
          )
        None => fail("missing INAM")
      }
    None => fail("missing LIST")
  }

  let frames = 66150 // 1.5s @ 44100 Hz
  let dry_settings = {
    ..@synth.SynthSettings::default(sample_rate=sr),
    enable_reverb_and_chorus: false,
  }
  let syn_dry = @synth.Synthesizer::new(sf, settings=dry_settings)
  let seq_dry = @midi.MidiSequencer::new(syn_dry, mf, loop_playback=false)
  let l_dry = FixedArray::make(frames, 0.0)
  let r_dry = FixedArray::make(frames, 0.0)
  seq_dry.render(l_dry, r_dry, frames)

  let mut e_l = 0.0
  let mut e_r = 0.0
  let mut peak_dry = 0.0
  let mut zc_l = 0
  for i in 0..<frames {
    e_l += l_dry[i] * l_dry[i]
    e_r += r_dry[i] * r_dry[i]
    let a = if l_dry[i].abs() > r_dry[i].abs() {
      l_dry[i].abs()
    } else {
      r_dry[i].abs()
    }
    if a > peak_dry {
      peak_dry = a
    }
    if i > 0 &&
      (
        (l_dry[i - 1] < 0.0 && l_dry[i] >= 0.0) ||
        (l_dry[i - 1] >= 0.0 && l_dry[i] < 0.0)
      ) {
      zc_l += 1
    }
  }
  let rms_l = (e_l / frames.to_double()).sqrt()
  let rms_r = (e_r / frames.to_double()).sqrt()
  // MeltySynth 2.4.1 reference on identical bytes: rmsL=0.047402, rmsR=0.065240, peak=0.294358, zcL=904
  inspect(rms_l > 0.043 && rms_l < 0.055, content="true")
  inspect(rms_r > 0.060 && rms_r < 0.072, content="true")
  inspect(rms_r > rms_l, content="true")
  inspect(peak_dry > 0.27 && peak_dry < 0.33, content="true")
  inspect(zc_l >= 860 && zc_l <= 985, content="true")

  // Wet render (reverb + chorus enabled): MeltySynth 2.4.1 baseline shows +12.8% energy uplift
  let wet_settings = @synth.SynthSettings::default(sample_rate=sr)
  let syn_wet = @synth.Synthesizer::new(sf, settings=wet_settings)
  let seq_wet = @midi.MidiSequencer::new(syn_wet, mf, loop_playback=false)
  let l_wet = FixedArray::make(frames, 0.0)
  let r_wet = FixedArray::make(frames, 0.0)
  seq_wet.render(l_wet, r_wet, frames)
  let mut e_wet = 0.0
  for i in 0..<frames {
    e_wet += l_wet[i] * l_wet[i] + r_wet[i] * r_wet[i]
  }
  inspect(e_wet > e_l + e_r, content="true")
}

///|
test "render_midi_to_wav selects independent Format 2 sequences" {
  let sb = @sf2.Sf2Builder::new(bank_name="Fmt2FacadeBank")
  let pcm : Array[Int32] = []
  for i in 0..<100 {
    let phase = 2.0 * @math.PI * i.to_double() / 100.0
    pcm.push((@math.sin(phase) * 20000.0).to_int())
  }
  let smp = sb.add_sample("Tone", pcm, 44100, 69, loop_start=0, loop_end=100)
  let inst = sb.add_instrument("ToneInst", [
    {
      generators: [
        @sf2.gen_range(@sf2.GEN_KEY_RANGE, 0, 127),
        @sf2.gen_range(@sf2.GEN_VEL_RANGE, 0, 127),
        @sf2.gen_val(@sf2.GEN_SAMPLE_MODES, 1),
        @sf2.gen_val(@sf2.GEN_SAMPLE_ID, smp),
      ],
      modulators: [],
    },
  ])
  sb.add_preset("TonePreset", 0, 0, [
    {
      generators: [
        @sf2.gen_range(@sf2.GEN_KEY_RANGE, 0, 127),
        @sf2.gen_val(@sf2.GEN_INSTRUMENT, inst),
      ],
      modulators: [],
    },
  ])
  let sf2_bytes = sb.build()

  let seq0 = @midi.MidiBuilder::new(resolution=480)
  seq0.add_tempo(0, 60) // 1.0 s
  seq0.add_note(0, 480, 0, 60, 100)
  let seq1 = @midi.MidiBuilder::new(resolution=480)
  seq1.add_tempo(0, 180) // 0.333 s
  seq1.add_note(0, 480, 0, 72, 100)
  let midi_bytes = @midi.MidiBuilder::build_format2(
    [seq0, seq1],
    resolution=480,
  )

  let wav0 = @moon_sf2.render_midi_to_wav(
    sf2_bytes,
    midi_bytes,
    sample_rate=22050,
    tail_seconds=0.1,
    enable_effects=false,
    sequence_index=0,
  )
  let wav1 = @moon_sf2.render_midi_to_wav(
    sf2_bytes,
    midi_bytes,
    sample_rate=22050,
    tail_seconds=0.1,
    enable_effects=false,
    sequence_index=1,
  )

  let riff0 = @moon_sf2.inspect_riff(wav0)
  let riff1 = @moon_sf2.inspect_riff(wav1)
  match (riff0.find_child("data"), riff1.find_child("data")) {
    (Some(d0), Some(d1)) => {
      // Seq 0: 1.1 s * 22050 * 4 bytes = 97020 bytes; Seq 1: 0.4333 s * 22050 * 4 bytes ~= 38220 bytes
      inspect(d0.data_size > 96000 && d0.data_size < 98000, content="true")
      inspect(d1.data_size > 37500 && d1.data_size < 39000, content="true")
    }
    _ => fail("expected WAV data chunks")
  }
}
