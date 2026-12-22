///|
test "MidiBuilder roundtrip, VLQ, tempo duration, and sequencer rendering" {
  let mb = @midi.MidiBuilder::new(resolution=480)
  mb.add_tempo(0, 120)
  mb.add_program_change(0, 0, 0)
  mb.add_note(0, 240, 0, 60, 100)
  mb.add_note(240, 240, 0, 64, 100)
  mb.add_note(480, 480, 0, 67, 110)
  let midi_bytes = mb.build()
  let mf = @midi.parse_midi(midi_bytes)
  inspect(mf.format, content="0")
  inspect(mf.track_count, content="1")
  inspect(mf.resolution, content="480")
  // 960 ticks at 120 BPM (480 PPQN) = 1.0 second
  inspect((mf.duration_seconds - 1.0).abs() < 1.0e-6, content="true")

  // Build simple SF2 and render MIDI through MidiSequencer
  let sb = @sf2.Sf2Builder::new(bank_name="Seq Bank")
  let pcm : Array[Int32] = []
  for i in 0..<100 {
    let angle = 2.0 * 3.141592653589793 * i.to_double() / 100.0
    pcm.push((@math.sin(angle) * 24000.0).to_int())
  }
  let smp = sb.add_sample("Wave", pcm, 44100, 69, loop_start=0, loop_end=100)
  let inst = sb.add_instrument("Lead", [
    {
      generators: [
        @sf2.gen_range(@sf2.GEN_KEY_RANGE, 0, 127),
        @sf2.gen_range(@sf2.GEN_VEL_RANGE, 0, 127),
        @sf2.gen_val(@sf2.GEN_SAMPLE_MODES, 1),
        @sf2.gen_val(@sf2.GEN_RELEASE_VOL_ENV, -2400),
        @sf2.gen_val(@sf2.GEN_SAMPLE_ID, smp),
      ],
      modulators: [],
    },
  ])
  sb.add_preset("Lead", 0, 0, [
    {
      generators: [
        @sf2.gen_range(@sf2.GEN_KEY_RANGE, 0, 127),
        @sf2.gen_val(@sf2.GEN_INSTRUMENT, inst),
      ],
      modulators: [],
    },
  ])
  let sf = @sf2.parse_sf2(sb.build())
  let syn = @synth.Synthesizer::new(
    sf,
    settings=@synth.SynthSettings::default(sample_rate=22050),
  )
  let seq = @midi.MidiSequencer::new(syn, mf)
  let n = 22050
  let left = FixedArray::make(n, 0.0)
  let right = FixedArray::make(n, 0.0)
  seq.render(left, right, n)
  let mut energy = 0.0
  for i in 0..<n {
    energy += left[i] * left[i] + right[i] * right[i]
  }
  inspect(energy > 1.0, content="true")
}

///|
test "parse_midi handles running status" {
  // Hand-crafted MThd + MTrk with running status NoteOn C4 -> E4
  let buf = @buffer.Buffer()
  buf.write_string_utf8("MThd")
  buf.write_uint_be(6U)
  buf.write_uint16_be(0U.to_uint16())
  buf.write_uint16_be(1U.to_uint16())
  buf.write_uint16_be(480U.to_uint16())
  buf.write_string_utf8("MTrk")
  // Track: delta 0, 0x90 60 100 | delta 10, 64 100 (running status) | delta 0, FF 2F 00
  let trk_payload = b"\x00\x90\x3c\x64\x0a\x40\x64\x00\xff\x2f\x00"
  buf.write_uint_be(trk_payload.length().reinterpret_as_uint())
  buf.write_bytesview(trk_payload)
  let mf = @midi.parse_midi(buf.to_bytes())
  inspect(mf.events.length(), content="3")
  debug_inspect(
    mf.events[1],
    content=(
      #|{
      #|  tick: 10,
      #|  kind: ChannelEvent(channel=0, command=144, data1=64, data2=100),
      #|}
    ),
  )
}

///|
test "MidiBuilder CC/PitchBend and mid-song tempo change duration" {
  let mb = @midi.MidiBuilder::new(resolution=480)
  mb.add_tempo(0, 120) // 0..480 ticks = 0.5 s
  mb.add_control_change(0, 0, 10, 0) // hard left pan
  mb.add_pitch_bend(0, 0, 8192)
  mb.add_note(0, 480, 0, 60, 100)
  mb.add_tempo(480, 60) // 480..960 ticks = 1.0 s
  mb.add_note(480, 480, 0, 64, 100)
  let mf = @midi.parse_midi(mb.build())
  // Total = 0.5 + 1.0 = 1.5 s
  inspect((mf.duration_seconds - 1.5).abs() < 1.0e-6, content="true")
}

///|
fn make_mtrk(payload : Bytes) -> Bytes {
  let buf = @buffer.Buffer()
  buf.write_string_utf8("MTrk")
  buf.write_uint_be(payload.length().reinterpret_as_uint())
  buf.write_bytesview(payload)
  buf.to_bytes()
}

///|
test "parse_midi handles multi-track SMF Type-1, SysEx, Meta, and sequencer loop/is_finished" {
  let out = @buffer.Buffer()
  out.write_string_utf8("MThd")
  out.write_uint_be(6U)
  out.write_uint16_be(1U.to_uint16()) // Format 1 (multi-track)
  out.write_uint16_be(3U.to_uint16()) // 3 tracks
  out.write_uint16_be(480U.to_uint16())
  // Track 0: tempo 120 BPM (07 A1 20) at tick 0, Meta Text at tick 0, tempo 60 BPM (0F 42 40) at tick 480, EOT
  out.write_bytesview(
    make_mtrk(
      b"\x00\xff\x51\x03\x07\xa1\x20\x00\xff\x01\x02hi\x83\x60\xff\x51\x03\x0f\x42\x40\x00\xff\x2f\x00",
    ),
  )
  // Track 1: SysEx at tick 0, NoteOn ch0 C4 at tick 240, NoteOff ch0 C4 at tick 720, EOT
  out.write_bytesview(
    make_mtrk(
      b"\x00\xf0\x02\x7e\x7f\x81\x70\x90\x3c\x64\x83\x60\x80\x3c\x00\x00\xff\x2f\x00",
    ),
  )
  // Track 2: ProgramChange ch1 at tick 0, NoteOn ch1 E4 at tick 120, NoteOff at tick 960, EOT
  out.write_bytesview(
    make_mtrk(
      b"\x00\xc1\x05\x78\x91\x40\x6e\x86\x48\x81\x40\x00\x00\xff\x2f\x00",
    ),
  )
  let mf = @midi.parse_midi(out.to_bytes())
  inspect(mf.format, content="1")
  inspect(mf.track_count, content="3")
  // Verify merged events are monotonically sorted by tick
  let mut prev_tick = 0
  let mut has_sysex = false
  let mut has_meta = false
  for ev in mf.events {
    inspect(ev.tick >= prev_tick, content="true")
    prev_tick = ev.tick
    match ev.kind {
      SysEx => has_sysex = true
      Meta(meta_type=1) => has_meta = true
      _ => ()
    }
  }
  inspect(has_sysex, content="true")
  inspect(has_meta, content="true")
  // 0..480 at 120 BPM (0.5 s) + 480..960 at 60 BPM (1.0 s) = 1.5 s
  inspect((mf.duration_seconds - 1.5).abs() < 1.0e-6, content="true")

  // Test MidiSequencer::is_finished and set_loop
  let mb = @midi.MidiBuilder::new(resolution=480)
  mb.add_tempo(0, 120)
  mb.add_note(0, 120, 0, 69, 100) // 0.125 s note
  let short_mf = @midi.parse_midi(mb.build())
  let sb = @sf2.Sf2Builder::new(bank_name="LoopSeq")
  let pcm : Array[Int32] = []
  for i in 0..<100 {
    let phase = 2.0 * @math.PI * i.to_double() / 100.0
    pcm.push((@math.sin(phase) * 20000.0).to_int())
  }
  let smp = sb.add_sample("S", pcm, 44100, 69, loop_start=0, loop_end=100)
  let inst = sb.add_instrument("I", [
    {
      generators: [
        @sf2.gen_range(@sf2.GEN_KEY_RANGE, 0, 127),
        @sf2.gen_val(@sf2.GEN_SAMPLE_MODES, 1),
        @sf2.gen_val(@sf2.GEN_ATTACK_VOL_ENV, -12000),
        @sf2.gen_val(@sf2.GEN_RELEASE_VOL_ENV, -6000),
        @sf2.gen_val(@sf2.GEN_SAMPLE_ID, smp),
      ],
      modulators: [],
    },
  ])
  sb.add_preset("P", 0, 0, [
    {
      generators: [
        @sf2.gen_range(@sf2.GEN_KEY_RANGE, 0, 127),
        @sf2.gen_val(@sf2.GEN_INSTRUMENT, inst),
      ],
      modulators: [],
    },
  ])
  let sf = @sf2.parse_sf2(sb.build())
  let syn = @synth.Synthesizer::new(
    sf,
    settings=@synth.SynthSettings::default(sample_rate=22050),
  )
  let seq = @midi.MidiSequencer::new(syn, short_mf)
  seq.set_loop(true)
  let l = FixedArray::make(4096, 0.0)
  let r = FixedArray::make(4096, 0.0)
  // Render 0.37s (> 0.125s note) while looping -> must not finish
  seq.render(l, r, 4096)
  seq.render(l, r, 4096)
  inspect(seq.is_finished(), content="false")
  // Disable looping and render until finished
  seq.set_loop(false)
  for _ in 0..<4 {
    seq.render(l, r, 4096)
  }
  inspect(seq.is_finished(), content="true")
}

///|
test "parse_midi error paths" {
  // Invalid MThd header
  try @midi.parse_midi(b"RIFF\x00\x00\x00\x06\x00\x00\x00\x01\x01\xe0") catch {
    err =>
      inspect(err.to_string().contains("Invalid MIDI header"), content="true")
  } noraise {
    _ => fail("expected InvalidHeader MThd")
  }
  // Unsupported SMPTE division (0x8000 bit set)
  try @midi.parse_midi(b"MThd\x00\x00\x00\x06\x00\x00\x00\x01\x80\x18") catch {
    err =>
      inspect(
        err.to_string().contains("Unsupported SMPTE MIDI time division"),
        content="true",
      )
  } noraise {
    _ => fail("expected UnsupportedDivision")
  }
  // Invalid MTrk header
  try
    @midi.parse_midi(
      b"MThd\x00\x00\x00\x06\x00\x00\x00\x01\x01\xe0BAD!\x00\x00\x00\x00",
    )
  catch {
    err => inspect(err.to_string().contains("expected 'MTrk'"), content="true")
  } noraise {
    _ => fail("expected InvalidHeader MTrk")
  }
  // Invalid running status (data byte before any status byte)
  try
    @midi.parse_midi(
      b"MThd\x00\x00\x00\x06\x00\x00\x00\x01\x01\xe0MTrk\x00\x00\x00\x03\x00\x40\x64",
    )
  catch {
    err =>
      inspect(
        err.to_string().contains("Invalid MIDI running status"),
        content="true",
      )
  } noraise {
    _ => fail("expected InvalidRunningStatus")
  }
  // Invalid VLQ (4 consecutive bytes with 0x80 set)
  try
    @midi.parse_midi(
      b"MThd\x00\x00\x00\x06\x00\x00\x00\x01\x01\xe0MTrk\x00\x00\x00\x04\x80\x80\x80\x80",
    )
  catch {
    err =>
      inspect(
        err.to_string().contains("Invalid variable-length quantity"),
        content="true",
      )
  } noraise {
    _ => fail("expected InvalidVlq")
  }

  // A channel event may not consume bytes beyond its declared MTrk payload,
  // even when those bytes happen to exist in the backing buffer.
  try
    @midi.parse_midi(
      b"MThd\x00\x00\x00\x06\x00\x00\x00\x01\x01\xe0MTrk\x00\x00\x00\x02\x00\x90\x3c\x64\x00\xff\x2f\x00",
    )
  catch {
    err =>
      inspect(
        err.to_string().contains("exceeds declared length"),
        content="true",
      )
  } noraise {
    _ => fail("expected track boundary error")
  }
}

///|
fn make_test_sf2_bytes() -> Bytes {
  let sb = @sf2.Sf2Builder::new(bank_name="MidiTestBank")
  let pcm : Array[Int32] = []
  for i in 0..<100 {
    let phase = 2.0 * @math.PI * i.to_double() / 100.0
    pcm.push((@math.cos(phase) * 24000.0).to_int())
  }
  let smp = sb.add_sample("Sine100", pcm, 44100, 69, loop_start=0, loop_end=100)
  let inst = sb.add_instrument("SineInst", [
    {
      generators: [
        @sf2.gen_range(@sf2.GEN_KEY_RANGE, 0, 127),
        @sf2.gen_range(@sf2.GEN_VEL_RANGE, 0, 127),
        @sf2.gen_val(@sf2.GEN_SAMPLE_MODES, 1),
        @sf2.gen_val(@sf2.GEN_DELAY_VOL_ENV, -32768),
        @sf2.gen_val(@sf2.GEN_ATTACK_VOL_ENV, -12000),
        @sf2.gen_val(@sf2.GEN_RELEASE_VOL_ENV, -6000),
        @sf2.gen_val(@sf2.GEN_SAMPLE_ID, smp),
      ],
      modulators: [],
    },
  ])
  sb.add_preset("SinePreset", 0, 0, [
    {
      generators: [
        @sf2.gen_range(@sf2.GEN_KEY_RANGE, 0, 127),
        @sf2.gen_val(@sf2.GEN_INSTRUMENT, inst),
      ],
      modulators: [],
    },
  ])
  sb.build()
}

///|
fn count_zero_crossings(buf : FixedArray[Double], count : Int32) -> Int32 {
  let mut zc = 0
  for i in 1..<count {
    if (buf[i - 1] < 0.0 && buf[i] >= 0.0) ||
      (buf[i - 1] >= 0.0 && buf[i] < 0.0) {
      zc += 1
    }
  }
  zc
}

///|
fn slice_energy(
  l : FixedArray[Double],
  r : FixedArray[Double],
  start : Int32,
  end : Int32,
) -> Double {
  let mut e = 0.0
  for i in start..<end {
    e += l[i] * l[i] + r[i] * r[i]
  }
  e
}

///|
test "SMF Format 2 preserves independent sequences, tempos, durations, and isolated playback" {
  // Sequence 0: 60 BPM, note C4 (key 60), 480 ticks = 1.0 s
  let seq0 = @midi.MidiBuilder::new(resolution=480)
  seq0.add_tempo(0, 60)
  seq0.add_note(0, 480, 0, 60, 100)

  // Sequence 1: 180 BPM, note C5 (key 72, 2x frequency), 480 ticks = 0.333333 s
  let seq1 = @midi.MidiBuilder::new(resolution=480)
  seq1.add_tempo(0, 180)
  seq1.add_note(0, 480, 0, 72, 100)

  let midi_bytes = @midi.MidiBuilder::build_format2(
    [seq0, seq1],
    resolution=480,
  )
  let mf = @midi.parse_midi(midi_bytes)
  inspect(mf.format, content="2")
  inspect(mf.track_count, content="2")
  inspect(mf.tracks.length(), content="2")
  inspect(mf.sequence_count(), content="2")

  // Each sequence keeps its own duration without cross-merging
  inspect((mf.sequence_duration(0) - 1.0).abs() < 1.0e-5, content="true")
  inspect((mf.sequence_duration(1) - 1.0 / 3.0).abs() < 1.0e-4, content="true")
  inspect(
    (mf.duration_seconds - mf.sequence_duration(0)).abs() < 1.0e-9,
    content="true",
  )
  inspect(mf.sequence_duration(2), content="0")
  inspect(mf.sequence_events(2).length(), content="0")

  // Verify sequence 0 contains ONLY key 60 and sequence 1 contains ONLY key 72
  let mut seq0_has_72 = false
  let mut seq1_has_60 = false
  for ev in mf.sequence_events(0) {
    match ev.kind {
      ChannelEvent(data1=72, ..) => seq0_has_72 = true
      _ => ()
    }
  }
  for ev in mf.sequence_events(1) {
    match ev.kind {
      ChannelEvent(data1=60, ..) => seq1_has_60 = true
      _ => ()
    }
  }
  inspect(seq0_has_72, content="false")
  inspect(seq1_has_60, content="false")
  inspect(mf.events == mf.sequence_events(0), content="true")

  // Render Sequence 0 vs Sequence 1 independently
  let sf = @sf2.parse_sf2(make_test_sf2_bytes())
  let sr = 22050
  let dry = {
    ..@synth.SynthSettings::default(sample_rate=sr),
    enable_reverb_and_chorus: false,
  }
  let frames = 22050 // 1.0 s

  let syn0 = @synth.Synthesizer::new(sf, settings=dry)
  let p0 = @midi.MidiSequencer::new(syn0, mf, sequence_index=0)
  inspect(p0.sequence_count(), content="2")
  let l0 = FixedArray::make(frames, 0.0)
  let r0 = FixedArray::make(frames, 0.0)
  p0.render(l0, r0, frames)

  let syn1 = @synth.Synthesizer::new(sf, settings=dry)
  let p1 = @midi.MidiSequencer::new(syn1, mf, sequence_index=1)
  let l1 = FixedArray::make(frames, 0.0)
  let r1 = FixedArray::make(frames, 0.0)
  p1.render(l1, r1, frames)

  // First 0.25 s (5512 frames): both active, Seq 1 (C5) has ~2x zero-crossings of Seq 0 (C4)
  let zc0 = count_zero_crossings(l0, 5512)
  let zc1 = count_zero_crossings(l1, 5512)
  inspect(zc0 > 80 && zc1 > zc0 + 80, content="true")

  // Window [0.60 s .. 0.90 s] (13230 .. 19845): Seq 0 (1.0 s) still sounding; Seq 1 (0.333 s) finished!
  let tail0 = slice_energy(l0, r0, 13230, 19845)
  let tail1 = slice_energy(l1, r1, 13230, 19845)
  inspect(tail0 > 1.0, content="true")
  inspect(tail1 < 1.0e-6, content="true")

  // select_sequence(1) on existing sequencer resets and matches fresh Seq 1 render
  let syn_sw = @synth.Synthesizer::new(sf, settings=dry)
  let p_sw = @midi.MidiSequencer::new(syn_sw, mf, sequence_index=0)
  let tmp_l = FixedArray::make(1024, 0.0)
  let tmp_r = FixedArray::make(1024, 0.0)
  p_sw.render(tmp_l, tmp_r, 1024)
  p_sw.select_sequence(1)
  let l_sw = FixedArray::make(frames, 0.0)
  let r_sw = FixedArray::make(frames, 0.0)
  p_sw.render(l_sw, r_sw, frames)
  let mut max_diff = 0.0
  for i in 0..<frames {
    let dl = (l_sw[i] - l1[i]).abs()
    if dl > max_diff {
      max_diff = dl
    }
  }
  inspect(max_diff < 1.0e-12, content="true")
}

///|
test "SMF Format 1 stable tie-breaking puts Tempo and CC/Program before NoteOn at equal ticks" {
  // Put NoteOn in track 0 BEFORE Tempo/Program/CC in track 1 at identical ticks
  let trk0 = @midi.MidiBuilder::new(resolution=480)
  trk0.add_note(0, 480, 0, 60, 100)
  trk0.add_note(480, 480, 0, 64, 100)

  let trk1 = @midi.MidiBuilder::new(resolution=480)
  trk1.add_tempo(0, 120)
  trk1.add_control_change(0, 0, 0, 0)
  trk1.add_program_change(0, 0, 5)
  trk1.add_tempo(480, 60)

  let mf = @midi.parse_midi(
    @midi.MidiBuilder::build_format1([trk0, trk1], resolution=480),
  )
  inspect(mf.format, content="1")
  inspect(mf.sequence_count(), content="1")
  inspect(mf.tracks.length(), content="2")
  // 0..480 at 120 BPM (0.5 s) + 480..960 at 60 BPM (1.0 s) = 1.5 s
  inspect((mf.duration_seconds - 1.5).abs() < 1.0e-6, content="true")

  // Verify tick 0 order: Tempo -> CC -> ProgramChange -> NoteOn
  let tick0_kinds : Array[String] = []
  for ev in mf.events {
    if ev.tick == 0 {
      match ev.kind {
        Tempo(_) => tick0_kinds.push("Tempo")
        ChannelEvent(command=0xB0, ..) => tick0_kinds.push("CC")
        ChannelEvent(command=0xC0, ..) => tick0_kinds.push("Program")
        ChannelEvent(command=0x90, ..) => tick0_kinds.push("NoteOn")
        _ => ()
      }
    }
  }
  debug_inspect(
    tick0_kinds,
    content="[\"Tempo\", \"CC\", \"Program\", \"NoteOn\"]",
  )

  // Verify tick 480 Tempo precedes tick 480 NoteOn even though Tempo came from track 1
  let tick480_kinds : Array[String] = []
  for ev in mf.events {
    if ev.tick == 480 {
      match ev.kind {
        Tempo(_) => tick480_kinds.push("Tempo")
        ChannelEvent(command=0x90, ..) => tick480_kinds.push("NoteOn")
        ChannelEvent(command=0x80, ..) => tick480_kinds.push("NoteOff")
        _ => ()
      }
    }
  }
  debug_inspect(tick480_kinds, content="[\"Tempo\", \"NoteOff\", \"NoteOn\"]")
}

///|
test "MidiSequencer sample-accurate non-64-aligned dispatch and chunk-size invariance" {
  // 24000 PPQN at 120 BPM (0.5 s / quarter) and 48000 Hz => 1 tick == 1 sample!
  let mb = @midi.MidiBuilder::new(resolution=24000)
  mb.add_tempo(0, 120)
  mb.add_note(17, 66, 0, 69, 100) // NoteOn at sample 17, NoteOff at sample 83
  mb.add_note(199, 101, 0, 72, 100) // NoteOn at sample 199, NoteOff at sample 300
  let mf = @midi.parse_midi(mb.build())
  let sf = @sf2.parse_sf2(make_test_sf2_bytes())
  let settings : @synth.SynthSettings = {
    ..@synth.SynthSettings::default(sample_rate=48000),
    block_size: 1,
    enable_reverb_and_chorus: false,
  }

  // Verify exact dispatch boundary at sample 17 without looking ahead
  let syn_probe = @synth.Synthesizer::new(sf, settings~)
  let seq_probe = @midi.MidiSequencer::new(syn_probe, mf)
  let p_l = FixedArray::make(64, 0.0)
  let p_r = FixedArray::make(64, 0.0)
  seq_probe.render(p_l, p_r, 17)
  inspect(seq_probe.current_sample, content="17")
  inspect(syn_probe.active_voice_count(), content="0")
  for i in 0..<17 {
    inspect(p_l[i] == 0.0, content="true")
  }
  seq_probe.render(p_l, p_r, 1)
  inspect(seq_probe.current_sample, content="18")
  inspect(syn_probe.active_voice_count(), content="1")
  inspect(p_l[0] != 0.0, content="true")

  // Render 400 frames using chunk sizes: 400 (full), 1, 17, 64, 250
  let total = 400
  let render_with_chunk = fn(chunk_size : Int32) -> FixedArray[Double] {
    let syn = @synth.Synthesizer::new(sf, settings~)
    let seq = @midi.MidiSequencer::new(syn, mf)
    let out_l = FixedArray::make(total, 0.0)
    let tmp_l = FixedArray::make(chunk_size, 0.0)
    let tmp_r = FixedArray::make(chunk_size, 0.0)
    let mut pos = 0
    while pos < total {
      let rem = total - pos
      let n = if rem < chunk_size { rem } else { chunk_size }
      seq.render(tmp_l, tmp_r, n)
      for i in 0..<n {
        out_l[pos + i] = tmp_l[i]
      }
      pos += n
    }
    out_l
  }

  let full = render_with_chunk(total)
  // Onset must be at exact sample 17
  let mut first_nz = -1
  for i in 0..<total {
    if full[i] != 0.0 {
      first_nz = i
      break
    }
  }
  inspect(first_nz, content="17")

  for cs in [1, 17, 64, 250] {
    let sliced = render_with_chunk(cs)
    let mut max_err = 0.0
    for i in 0..<total {
      let d = (sliced[i] - full[i]).abs()
      if d > max_err {
        max_err = d
      }
    }
    inspect(max_err == 0.0, content="true")
  }
}

///|
test "MidiSequencer zero cumulative clock drift across fractional loops and chunk sizes" {
  // Duration = 445.41 samples at 44100 Hz (non-integer loop length!)
  // 480 PPQN, 120 BPM => 194 ticks = 0.202083333 s; use 10 ticks = 0.0104166667 s = 459.375 samples
  let mb = @midi.MidiBuilder::new(resolution=480)
  mb.add_tempo(0, 120)
  mb.add_note(0, 10, 0, 69, 100)
  let mf = @midi.parse_midi(mb.build())
  let sf = @sf2.parse_sf2(make_test_sf2_bytes())
  let settings : @synth.SynthSettings = {
    ..@synth.SynthSettings::default(sample_rate=44100),
    block_size: 1,
    enable_reverb_and_chorus: false,
  }

  let total = 9500 // > 20 loops (20 * 459.375 = 9187.5 samples)
  let run_looped = fn(chunk_size : Int32) -> (FixedArray[Double], Int64) {
    let syn = @synth.Synthesizer::new(sf, settings~)
    let seq = @midi.MidiSequencer::new(syn, mf, loop_playback=true)
    let out_l = FixedArray::make(total, 0.0)
    let tmp_l = FixedArray::make(chunk_size, 0.0)
    let tmp_r = FixedArray::make(chunk_size, 0.0)
    let mut pos = 0
    while pos < total {
      let rem = total - pos
      let n = if rem < chunk_size { rem } else { chunk_size }
      seq.render(tmp_l, tmp_r, n)
      for i in 0..<n {
        out_l[pos + i] = tmp_l[i]
      }
      pos += n
    }
    (out_l, seq.next_event_sample)
  }

  let (ref_l, ref_next) = run_looped(total)
  // After 9500 samples: 20 loops completed (20 * 459.375 = 9187.5), loop 21 ends at 21 * 459.375 = 9646.875 -> 9647
  inspect(ref_next, content="9647")

  for cs in [17, 64, 250] {
    let (sl, s_next) = run_looped(cs)
    inspect(s_next == ref_next, content="true")
    let mut max_err = 0.0
    for i in 0..<total {
      let d = (sl[i] - ref_l[i]).abs()
      if d > max_err {
        max_err = d
      }
    }
    inspect(max_err == 0.0, content="true")
  }
}

///|
test "MidiSequencer + Synthesizer block_size [16, 64, 256] and chunk-size [1, 17, 64, 250] invariance (dry & wet)" {
  let mb = @midi.MidiBuilder::new(resolution=24000)
  mb.add_tempo(0, 120)
  mb.add_control_change(0, 0, 91, 80) // reverb send
  mb.add_control_change(0, 0, 93, 64) // chorus send
  mb.add_note(17, 66, 0, 69, 100) // NoteOn at sample 17, NoteOff at sample 83
  mb.add_note(199, 101, 0, 72, 100) // NoteOn at sample 199, NoteOff at sample 300
  let mf = @midi.parse_midi(mb.build())
  let sf = @sf2.parse_sf2(make_test_sf2_bytes())
  let total = 400

  let render_combo = fn(
    enable_effects : Bool,
    block_size : Int32,
    chunk_size : Int32,
  ) -> (FixedArray[Double], FixedArray[Double]) {
    let settings : @synth.SynthSettings = {
      ..@synth.SynthSettings::default(sample_rate=48000),
      block_size,
      enable_reverb_and_chorus: enable_effects,
    }
    let syn = @synth.Synthesizer::new(sf, settings~)
    let seq = @midi.MidiSequencer::new(syn, mf)
    let out_l = FixedArray::make(total, 0.0)
    let out_r = FixedArray::make(total, 0.0)
    let tmp_l = FixedArray::make(chunk_size, 0.0)
    let tmp_r = FixedArray::make(chunk_size, 0.0)
    let mut pos = 0
    while pos < total {
      let rem = total - pos
      let n = if rem < chunk_size { rem } else { chunk_size }
      seq.render(tmp_l, tmp_r, n)
      for i in 0..<n {
        out_l[pos + i] = tmp_l[i]
        out_r[pos + i] = tmp_r[i]
      }
      pos += n
    }
    (out_l, out_r)
  }

  for enable_effects in [false, true] {
    let (ref_l, ref_r) = render_combo(enable_effects, 64, total)
    let mut ref_onset = -1
    for i in 0..<total {
      if ref_l[i] != 0.0 || ref_r[i] != 0.0 {
        ref_onset = i
        break
      }
    }
    inspect(ref_onset, content="17")
    for block_size in [16, 64, 256] {
      for chunk_size in [1, 17, 64, 250, total] {
        let (out_l, out_r) = render_combo(
          enable_effects, block_size, chunk_size,
        )
        let mut onset = -1
        for i in 0..<total {
          if out_l[i] != 0.0 || out_r[i] != 0.0 {
            onset = i
            break
          }
        }
        inspect(onset, content="17")
        let mut max_err = 0.0
        for i in 0..<total {
          let dl = (out_l[i] - ref_l[i]).abs()
          let dr = (out_r[i] - ref_r[i]).abs()
          if dl > max_err {
            max_err = dl
          }
          if dr > max_err {
            max_err = dr
          }
        }
        inspect(max_err < 1.0e-12, content="true")
      }
    }
  }
}
