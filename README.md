# Real-Time Video Effect Processing via Dynamic Partial Reconfiguration on Zynq-7000 FPGA

**Course:** CS G553 Reconfigurable Computing — Mini-Project  
**Group:** G8 | **Section:** P1  
**Authors:**  
- **Iffat S.** (2024A3PS0492H)  
- **Kaushik Varma Viswaraju** (2024AAPS0435H)  
*Department of Electrical and Electronics Engineering, BITS Pilani, Hyderabad Campus*

---

## 1. Project Overview

This project demonstrates hardware-accelerated real-time video streaming with Dynamic Partial Reconfiguration (DPR / DFX) on the Digilent ZedBoard (AMD Zynq-7000 SoC, `xc7z020clg484-1`). 

The system streams run-length encoded (RLE) video (Bad Apple sequence, 10 fps) from DDR memory via AXI DMA into an FPGA video processing pipeline driving a 640×480 @ 60 Hz VGA display. An onboard slide switch (`SW0`) triggers on-the-fly hot-swapping between two interchangeable hardware pixel effect filters (`fx_mono` and `fx_invert`) inside a dedicated Reconfigurable Partition (RP). 

During reconfiguration, an autonomous hardware decoupler routes unmodified frame-store pixels directly to the display, preventing undefined boundary-net states and ensuring tear-free, glitch-free continuous playback with **zero dropped frames**.

---

## 2. Key Results

- **Bitstream Compaction:** Partial bitstream is **383 KB** (90.5% reduction over the 4.05 MB full bitstream), enabling sub-millisecond PCAP loading.
- **Resource Utilization:** Entire system occupies under **4%** of device Slice LUTs (2,097 LUTs) and 21 Block RAM tiles (19 for double-buffered frame store). The reconfigurable partition occupies 47 LUTs (`fx_mono`) / 41 LUTs (`fx_invert`) within a 3,200-LUT floorplanned pblock.
- **Timing Closure:** Zero failing timing endpoints across all 8,058 nets. Worst Negative Slack (WNS) is **+2.890 ns** in the 100 MHz AXI domain ($F_{\max} \approx 140.6\text{ MHz}$) and **+26.895 ns** in the 25.2 MHz pixel domain.
- **Power & Thermal:** Total on-chip power is **1.822 W** (1.671 W dynamic, 0.150 W static) with PL dynamic accounting for only 0.138 W. Junction temperature operates comfortably at **46.0 °C** (39.0 °C safety margin).

---

## 3. Repository Structure

```
.
├── how_it_works.md          # Comprehensive architectural and data flow walkthrough
├── results.md               # Detailed post-implementation resource, timing, and power metrics
├── source/
│   ├── README.md            # Directory manifest and memory architecture notes
│   ├── verilog/             # Verilog/SystemVerilog RTL source files
│   │   ├── effects/         # Reconfigurable modules (fx_mono, fx_invert, pixel_effect_bb)
│   │   ├── generated/       # Vivado block design wrapper (video_bd_wrapper.v)
│   │   ├── testbench/       # Simulation testbench (dfx_tb.sv) & reference model
│   │   ├── v_decoder.sv     # AXI-Stream RLE video decoder
│   │   ├── video_frame_store.sv       # Double-buffered BRAM frame store & VGA timing
│   │   ├── video_stream_display_dfx.sv # Display pipeline with decoupler & RP slot
│   │   ├── video_stream_display_dfx_wrapper.v # Block design AXI wrapper
│   │   └── zed_vga_out.v    # 4-bit per channel VGA DAC formatter
│   ├── constraints/         # Physical pin and I/O constraints (zedboard_vga.xdc)
│   ├── bitstreams/          # Full and partial bitstreams (.bit, .bin) & ps7_init.tcl
│   ├── firmware/            # Bare-metal C driver (main.c) & compiled ELF (video_dfx.elf)
│   ├── scripts/             # Build and JTAG execution shell scripts (zed_dfx.sh, build_dfx.sh)
│   └── tcl/                 # Vivado automation scripts (block design, DFX flow, CDC constraints)
└── .gitignore               # Ignores temporary Vivado/Vitis logs and OS artifacts
```

---

## 4. Documentation & References

- See [`how_it_works.md`](how_it_works.md) for detailed descriptions of the AXI-Stream handshakes, double-buffered ping-pong memory management, glitch-free decoupling, and PCAP driver.
- See [`results.md`](results.md) for full breakdown tables of resource utilization, critical path timing, and power dissipation.
- See [`source/README.md`](source/README.md) for module-level source descriptions and build instructions.
