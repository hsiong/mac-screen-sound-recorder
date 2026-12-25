# Screen Sound Recorder

English | [简体中文](docs/zh-CN/README-cn.md)

**Record any part of your Mac screen with the computer's sound and your voice, without installing a virtual audio driver.**

On macOS 14, the built-in recorder (Shift + Command + 5) can record a microphone, but not the sound your Mac is playing. Screen Sound Recorder keeps the same simple flow, drag an area and press record, and adds the missing sound.

![A selected area with a bar below it: record computer sound, choose a microphone, start](docs/images/readme/select-area.png)

*Choose the area, the computer's sound and a microphone in one place. The page inside the frame is sample content.*

## Highlights

- **Both sounds in one MP4.** Record the computer, your voice, or only one of them.
- **Any area of the screen.** Drag, move and resize it. The area is remembered for next time.
- **You can see that sound is arriving.** Each sound has its own level meter, and the result says whether each one was recorded.
- **Works with Bluetooth headsets.** Their microphones change the sound format while in use, so the format is read from every piece of sound instead of being assumed.
- **Stays on your Mac.** The app has no network code and keeps no temporary copies.

![The recording bar with two level meters, and the card shown after a recording](docs/images/readme/recording-and-result.png)

*Left: while recording. Right: after recording. Neither is part of the video.*

## Install

Requires macOS 13 or later and Apple's Command Line Tools (`xcode-select --install`). The full Xcode is not needed. So far it has been used on macOS 14 with Apple silicon.

```bash
git clone https://github.com/hsiong/mac-screen-sound-recorder.git
cd mac-screen-sound-recorder
sh scripts/build_app.sh --install
```

Then open **Screen Sound Recorder** from Applications. macOS asks for three permissions:

1. **Screen recording.** Choose **Open System Settings**, turn on Screen Sound Recorder, then choose **Quit & Reopen**.
2. **Microphone.** Needed only to record your voice.
3. **Desktop folder.** Needed to save the videos there.

> The app is signed only for the Mac it was built on. macOS therefore asks for permission again after every rebuild.

## Use

1. Press **Ctrl + Shift + 5**. This is Ctrl, not Command as in the built-in recorder.
2. Drag out an area.
3. Choose the sounds. For computer sound only, set **Voice** to **Don't record my voice**.
4. Press **Start** or Return.
5. Press **Ctrl + Shift + 5** again, or **Stop**.

Videos are saved on the **Desktop**. They are never deleted automatically.

The menu bar icon opens the recordings folder and has these options:

| Option | What it does |
| --- | --- |
| Boost a quiet voice | Raises a quiet microphone. On by default; background noise rises a little too, up to a limit. |
| Open at login | Off by default. |
| Language | English (default) or Chinese. |

## Good to know

- **Wear headphones** when recording both sounds. With speakers, the microphone hears the computer again and you get an echo.
- One recording covers one area on one screen.
- Large areas make large files. A 1300 × 900 point area on a Retina screen took about 180 MB per minute.
- Recording does not start with less than 1 GB free, and stops and saves early when the disk is almost full.
- If the app or the Mac stops unexpectedly, the last few seconds can be lost. The rest stays playable.

## How it works

ScreenCaptureKit delivers the picture and the computer's sound, and AVFoundation delivers the microphone. Both sounds are converted to 48 kHz, lined up by their timestamps, mixed, and written straight into the final MP4.

Bluetooth sound may arrive up to one second late without being lost. A microphone that disconnects or goes quiet is reconnected while the computer's sound keeps recording.

| Folder | Contents |
| --- | --- |
| `Sources/Core` | Screen, microphone, mixing and video writing |
| `Sources/UI` | Area selection, bars and result card |
| `Sources/App` | Menu bar, shortcut, permissions and recording flow |
| `Checks` | Automatic checks |

## Development

```bash
sh scripts/check.sh                 # check sound, video writing and area selection
sh scripts/build_app.sh             # build into build/
sh scripts/render_readme_images.sh  # update the images on this page
```

The checks send simulated pictures and sound through the real recording code and read the finished MP4 back. They cover headset formats, format changes, late sound, lost devices and invalid data. They need no permission and never record your screen or microphone.

## License

[Apache License 2.0](LICENSE)
