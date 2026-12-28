<img src="/screenshot_mac.png?raw=true" alt="Mac screenshot" align="right">

This is a port of Glypha III from its Mac OS/QuickDraw version (1995) to modern operating systems.

> Glypha III is a classic arcade game originally created by John Calhoun in which you are placed inside an Egyptian temple with only your lance and a winged steed to aid you. Here you are forced to do battle with Sphinxes in order to gain the honour of a place on the High Scores list. The game is based on Joust and features sound and the original animated graphics.

### Build

([CMake](https://cmake.org) 3.14+ is required)

macOS (12 or later, with Xcode):

1. `make mac`

iPhone and iPad (iOS 15 or later), with your own bundle id and Apple team:

1. `make ios BUNDLE_ID=com.example.glypha TEAM_ID=ABCDE12345`
2. Run it on your device from the Xcode project that opens

Windows:

1. `mkdir build`
2. `cd build`
3. `cmake -DCMAKE_BUILD_TYPE=Release ..`
4. `cmake --build . --config Release`

Linux:

1. `make qt`

Ubuntu dependencies:
1. Qt
2. `sudo apt install libgl1-mesa-dev`

### Sounds

The sounds in `resources/sounds` are new. `tools/make-sounds.py` builds each one from noise and sine waves, modelled on the 1995 sound it replaces. Those are kept in `resources/sounds/original`. Only the Mac, iPhone and iPad builds have been tried with the new sounds.

### Links

- Originally developed by John Calhoun:  
<http://www.softdorothy.com>  
<https://github.com/softdorothy/glypha_III>

- Mac OS X port by Mark Pazolli:  
<http://sourceforge.net/projects/vitality/files/glypha-iii>

- Glypha - Then and Now  
<http://boredzo.org/glypha>

- Icon by etherbrian  
<http://etherbrian.org>
