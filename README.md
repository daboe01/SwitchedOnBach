<div align="center">

# Switched-On Bach II

**A modular synthesizer for the browser, patched by hand, playing Bach one line at a time.**

Built with [Cappuccino](https://github.com/cappuccino/cappuccino) and the Aristo3 theme · Web Audio · no plugins, no build step for the app itself

<!-- SCREENSHOT: replace screenshot.png with your own capture (about 1440 × 900 works well) -->
![Switched-On Bach II: three Moog-style voices patched on the patchbay](screenshot.png)

</div>

---

In 1968 Wendy Carlos recorded Bach on a Moog modular synthesizer, one monophonic
line at a time, with patch cables and a lot of patience. *Switched-On Bach II* is a
small homage to that idea: a patchbay in your browser where you wire oscillators,
filters and envelopes together and hear Bach come out of the result.

It opens with the Prelude in C major, BWV 846, split into three voices. Pull a
cable, turn a knob, and the sound changes while it plays. Drop a MIDI file on it
and it plays that instead.

## Features

- **A real patchbay.** Drag from an output jack to an input jack to patch a cable; drag a
  plugged cable away to pull it out. Cables sag like real ones and are coloured by
  what they carry.
- **Sample-accurate Web Audio.** Audio and modulation cables are genuine Web Audio
  connections; envelopes and LFOs modulate filter cutoff and amplifier gain at audio rate.
- **Tight timing.** Notes are scheduled ahead of time by a look-ahead scheduler, so
  dragging modules around never makes the music stumble.
- **Live editing.** Every knob changes the sound immediately, during playback.
- **MIDI import.** Open or drop any Standard MIDI File. Chords are split into
  monophonic lines, the way Carlos overdubbed them, and the lines are dealt out to
  the voices from the top down.
- **A proper instrument panel.** Inspector for the selected module, oscilloscope with
  a spectrum behind the trace, activity lights on every module, tempo and loop control.

## Quick start

The app needs a Cappuccino build that includes the **Aristo3** theme, which lives on
the `Aristo3` branch of [daboe01/cappuccino](https://github.com/daboe01/cappuccino).

```sh
# 1. build Cappuccino with Aristo3 (needs Node.js)
git clone -b Aristo3 https://github.com/daboe01/cappuccino.git
cd cappuccino
npm install
CAPP_BUILD=$HOME/cappuccino-build npx jake release

# 2. link the frameworks into this project
cd /path/to/SwitchedOnBach
mkdir -p Frameworks
for f in Objective-J Foundation AppKit; do
  ln -s $HOME/cappuccino-build/Release/$f Frameworks/$f
done

# 3. serve it (opening index.html from disk does not work)
python3 -m http.server 8000
```

Then open <http://localhost:8000> in a current Safari, Chrome or Firefox and press the
space bar.

## Playing it

| Do this | To |
|---|---|
| <kbd>Space</kbd> | play and stop |
| Drag from an output (right edge) to an input (left edge) | patch a cable |
| Drag a plugged input away | unplug a cable |
| Click a module | edit it in the inspector |
| <kbd>Shift</kbd>-click, or drag a box on the background | select several modules |
| <kbd>Delete</kbd> | remove the selected modules |
| **Music › Open MIDI File…**, or drop a `.mid` file on the window | play something else |
| **Add Module › Restore Factory Patch** | start over |

### Cable colours

| Colour | Signal | Carries |
|---|---|---|
| 🟧 Amber | Audio | sound, between sources, filters and effects |
| 🟪 Violet | Control voltage | modulation from envelopes and LFOs |
| 🟩 Green | Pitch | which note to play, from a sequencer |
| 🟥 Red | Gate | when a note starts and stops |

Pitch and gate only plug into pitch and gate inputs. Audio and control voltage are both
voltages, so, as on a real modular, you may patch one into the other.

## The modules

| Module | What it does |
|---|---|
| **Sequencer** | Plays one line of the score as pitch and gate events |
| **Oscillator** | Sawtooth, square, triangle or sine, with glide, fine tune and a detuned twin |
| **Noise** | White noise for breath and wind |
| **Ladder Filter** | 24 dB low-pass in the spirit of the Moog ladder, with cutoff modulation |
| **Amplifier** | VCA: opened by an envelope, or a steady drone when nothing is patched into CV |
| **Envelope** | ADSR contour, triggered by a gate |
| **LFO** | Slow oscillator for vibrato and filter sweeps |
| **Mixer** | Four channels into one |
| **Tape Echo** | Feedback delay whose repeats get darker |
| **Hall** | Convolution reverb with a generated room |
| **Output** | Your speakers, through a gentle limiter |

## MIDI files

Format 0 and format 1 Standard MIDI Files are read entirely in the browser; nothing is
uploaded anywhere.

The voices are monophonic, so each track is split into single-note lines, highest note
first: a track called *Organ* with three-note chords becomes *Organ*, *Organ 2* and
*Organ 3*. The highest line goes to the top voice, and a fourth voice is patched in
automatically when a file needs one. Any line can be picked under **Voice** in a
sequencer's inspector; add more sequencers for files with more lines.

Good to know:

- timing is quantised to 24 steps per beat, which fits 32nd notes and triplets exactly;
- a file plays at its opening tempo, later tempo changes are ignored;
- drums on channel 10 are left out;
- the [Mutopia Project](https://www.mutopiaproject.org) has free, public-domain Bach scores with MIDI files.

`test-chorale.mid` is a tiny file for trying the import.

## How it is built

```
index.html          loading screen, boots Objective-J
main.j              application entry point
AppController.j     window, transport bar, inspector, factory patch, MIDI loading
SBSynthEngine.j     turns the patch into a Web Audio graph; look-ahead scheduler
SBModules.j         module catalogue: jacks, parameters, colours, signal rules
SBScore.j           scores as monophonic lines on a step grid; the built-in prelude
SBMidiFile.j        Standard MIDI File reader and chord-to-line splitter
SBViews.j           inspector, oscilloscope, bars
EFLaceView.j        the patchbay: cables, selection, connecting and unplugging
EFView.j            a module card with its jacks
```

The patch is plain key-value data (one dictionary per module, one per jack, cables as
references between jacks), bound to the patchbay through Cappuccino bindings. The
engine rebuilds its Web Audio graph from that data whenever a cable changes, and
changes single parameters in place when a knob moves.

## Credits

- Music: Johann Sebastian Bach, Prelude in C major, BWV 846, from *The Well-Tempered Clavier*, Book I (1722).
- Inspiration: Wendy Carlos, *Switched-On Bach* (1968). This project is a homage and is not affiliated with her or her recordings.
- Patchbay: a Cappuccino port of EFLaceView by Edouard Fischer.
- Framework: [Cappuccino](https://github.com/cappuccino/cappuccino) with the Aristo3 theme.

## License

MIT, see [LICENSE](LICENSE).

`EFLaceView.j` and `EFView.j` are based on Edouard Fischer's EFLaceView. His original
code remains under its BSD licence, which is reproduced in full in LICENSE; the
Cappuccino port and all later changes are MIT.
