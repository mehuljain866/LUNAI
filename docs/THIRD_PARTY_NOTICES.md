# Third-party notices

## OneiOS camera-provider research reference

- Project: OneiOS
- Repository: https://github.com/akshaynexus/OneiOS
- Pinned research checkout: c801314e0f97ca7f1fbd4cc4446667c5462ecf19
- Licence: MIT
- Copyright: Copyright (c) 2026 akshaynexus and OneiOS contributors

The iOS 27 CMCapture provider contract in guest/camera/provider.m was cross-checked against the OneiOS camera implementation and its device findings. In particular, this work uses the documented ModuleInfo / nonzero ModuleFocusID requirement, stream output negotiation, passive sensor-raw output handling, and CoreVideo raw-pool property shape as engineering references.

The Xclipse implementation is independently adapted to this fork's provider ABI and Android Camera2 socket protocol. It does not include OneiOS's kernel camera transport, Android HAL, binaries, or proprietary firmware. Sensor-raw outputs remain passive; actual photos are delivered as processed YUV through this fork's full-resolution StillImage stream.

### MIT licence text

MIT License

Copyright (c) 2026 akshaynexus and OneiOS contributors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
