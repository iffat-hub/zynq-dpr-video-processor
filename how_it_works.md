# How the Project Works

## 1. What it does

The ZedBoard plays the *Bad Apple* video on a VGA monitor. Slide switch SW0 picks a colour effect: down gives the original black-on-white picture, up gives the inverted picture. Flipping the switch reprograms only one small region of the FPGA while the video keeps playing. This is dynamic partial reconfiguration (DPR), which Vivado calls Dynamic Function eXchange (DFX). The rest of the FPGA keeps running throughout a swap: the video pipeline, the memory transfers and the screen timing.

## 2. Overall data flow

```
 DDR memory              Zynq ARM processor
 (compressed video  ──►  - starts DMA transfers frame by frame
  + 2 partial            - watches SW0
  bitstreams)            - loads partial bitstreams through PCAP
      │                          │ AXI (control)
      ▼ AXI DMA                  ▼
 ┌─────────────────────────── FPGA fabric (static) ──────────────────────────┐
 │  Stream FIFO ──► RLE decoder ──► Frame store ──► [ EFFECT REGION ] ──► Mux ──► VGA
 │  (100 MHz →       (runs →         (2 frame         (reconfigurable)     ▲
 │   25.2 MHz)        pixels)         buffers +                            │
 │                                    video timing)   plain pixel ─────────┘
 │                                                    decouple ◄── GPIO
 └───────────────────────────────────────────────────────────────────────────┘
```

1. **Video storage.** The video is stored compressed with run-length encoding (RLE). Each 32-bit word means "N pixels of colour C". The compressed video sits in DDR memory, built into the firmware.
2. **DMA.** The processor tells the AXI DMA to send one frame's words. The DMA reads them from DDR and streams them into the FPGA.
3. **Clock crossing.** A FIFO carries the stream from the 100 MHz processor clock to the 25.2 MHz pixel clock, the standard rate for 640×480 at 60 Hz.
4. **Decoding.** The RLE decoder expands each word into individual pixels.
5. **Frame store.** It writes the pixels into one of two frame buffers in block RAM. Meanwhile it reads the other buffer out to the screen in step with the VGA timing.
6. **Effect.** Each displayed pixel passes through the reconfigurable effect region, then out to the VGA connector.
7. **Swapping effects.** When SW0 changes, the processor first decouples the region, so the screen shows plain pixels and ignores the region's undefined outputs. It then writes the new partial bitstream (about 383 KB) through the processor's configuration port (PCAP). Finally it re-couples the region, and the new effect starts at the next frame.

The source video is 10 frames per second; each frame is shown 6 times to fill 60 Hz.

## 3. The Verilog files

### `v_decoder.sv`: RLE decoder
- **Interface:** AXI-Stream in and AXI-Stream out.
- **Input word layout:** bit 31 is the pixel colour; bits 30–0 are the run length.
- **Operation:**
  - It accepts a new word only when the previous run has finished. It stores the colour and loads a down-counter with the length.
  - While the counter is non-zero, it outputs one pixel of that colour per clock and counts down. A zero-length word produces no pixels.
  - It uses AXI-Stream valid/ready handshaking in both directions. If the frame store is busy, the decoder pauses, and it in turn stops accepting input.

### `video_frame_store.sv`: double-buffered frame memory and video timing
- **Memory:** a 1-bit-wide block RAM holding **two** 640×480 frames, called pages.
- **Write side:** decoded pixels go into the *back* page in order. When a full frame (307,200 pixels) has been written, the page is marked *pending* and further input is blocked.
- **Read side:** horizontal and vertical counters generate 640×480 timing (800×525 total, including blanking and sync pulses). During the visible area, the pixel is read from the *front* page. hsync and vsync are produced as active-low pulses.
- **Page swap:** done only at the start of vertical blanking, so a frame is never shown half old and half new. Each frame is held for 6 refreshes, which turns 10 fps into 60 Hz. If the next frame isn't ready yet, the current one keeps being shown.
- **Status for the processor:**
  - A count of frames shown, passed to the 100 MHz clock domain in Gray code through two-flop synchronizers.
  - A "frame valid" flag and a "page pending" flag.
  - LED outputs for debugging.

### `video_stream_display_dfx.sv`: static display top with the effect slot
- **Instances:** it contains the decoder, the frame store, and the reconfigurable `pixel_effect` instance.
- **Raster position:** it counts x, y and a frame number from the frame store's timing outputs. These go to the effect, so future effects could depend on position or time.
- **Decoupling:**
  - A GPIO bit from the processor passes through a two-flop synchronizer.
  - When decoupling is requested, it takes effect **immediately**, because reconfiguration may start right after. Releasing it waits for the next vertical sync.
  - While decoupled, an output multiplexer sends the plain frame-store pixel to the screen instead of the effect's output.
- **Output register:** a register after the multiplexer cleans up timing. hsync, vsync and the active-video signal are delayed by one cycle to stay aligned.
- **Extra status bits:**
  - bit 2: the effect is decoupled.
  - bit 3: the synchronized state of switch SW0.
  
  Both are added to the status word the processor reads.

### `video_stream_display_dfx_wrapper.v`: block-design wrapper
A thin wrapper that adds interface attributes, so Vivado's block design treats the ports as an AXI-Stream bus, clocks and resets. It holds no logic of its own.

### `effects/pixel_effect_bb.sv`: reconfigurable slot declaration
Declares the effect module's ports with an empty body, marked as a black box:
- inputs: clock, pixel, active-video, x, y, frame number;
- output: 24-bit RGB.

The static design is synthesized against this empty declaration, which leaves a hole for the reconfigurable modules.

### `effects/fx_mono.sv`: "original colours" module
Outputs white where the pixel is 1 and black where it is 0, inside the visible area. Outside it, it outputs black.

### `effects/fx_invert.sv`: "inverted colours" module
Outputs the opposite: white where the pixel is 0, black where it is 1. Blanking stays black so the monitor still sees normal blanking levels.

Both effects have identical ports, so either can be loaded into the same region.

### `zed_vga_out.v`: VGA formatting
The ZedBoard VGA connector uses 4 bits per colour through resistor ladders. This module takes the top 4 bits of each 8-bit colour channel from the 24-bit RGB value.

### `generated/video_bd_wrapper.v`: top level (generated by Vivado)
Vivado generates this top-level file from the block design. It connects:
- the ARM processing system;
- the AXI DMA and the two AXI interconnects (control and memory);
- the stream FIFO, the clock wizard (100 MHz → 25.2 MHz) and the reset blocks;
- the GPIO, the display and the VGA output.

### `testbench/dfx_tb.sv`: simulation testbench
Runs the DFX display and the original non-DFX display side by side on the same input. It checks that:
- the DFX design's output equals the original one cycle later: plain pixels when decoupled, the effect's pixels when coupled;
- the effect is never switched **on** in the middle of a frame;
- the x/y position given to the effect is correct;
- the status bits report the decoupled state and the switch correctly.

It is run once with each effect. `testbench/video_stream_display.sv` is the original display used as the reference.

## 4. Constraints: `zedboard_vga.xdc`
Assigns the 100 MHz oscillator pin, the 14 VGA pins, LEDs LD0–LD3 and slide switch SW0 to physical pins, with their I/O voltage standards. Timing constraints for the clock-domain crossings are applied by separate Tcl scripts. They target only the specific synchronizer flip-flops, not whole clock domains.

## 5. How the partial reconfiguration build works
1. Synthesize the static design with the effect left as an empty black box.
2. Synthesize each effect (`fx_mono`, `fx_invert`) on its own.
3. Insert `fx_mono` into the static design. Mark the effect cell as reconfigurable, and give it a fixed rectangular area of the chip (a *pblock*).
4. Place and route, then write the full bitstream and the `fx_mono` partial bitstream.
5. Remove the effect, lock all static placement and routing, insert `fx_invert`, and route only the region. This writes the `fx_invert` partial bitstream.
6. Run `pr_verify`, which confirms both configurations share exactly the same static design. That is what makes it safe to swap one partial bitstream for the other on the board.

## 6. Processor firmware (`firmware/main.c`)
- **Start-up:** sets up the DMA and the configuration port (PCAP), and checks that both embedded partial bitstreams are valid.
- **Video playback:** for each frame, it starts one DMA transfer, then waits on the hardware's frame counter. This keeps it at most two frames ahead of the screen.
- **Switch handling:** between transfers it polls SW0 about every 1 ms. When the switch has stayed in a new position for 20 polls, it swaps the effect:
  1. Decouple the effect, then confirm it in status bit 2.
  2. Send the matching partial bitstream through PCAP and wait for "done".
  3. Re-couple, and print over UART how many frames were shown during the swap.
- **After the video ends:** the last frame stays on screen and the switch still works.
