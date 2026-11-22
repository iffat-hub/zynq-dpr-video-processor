# Implementation Results: ZedBoard Video Player with Partial Reconfiguration

**Target:** ZedBoard, Zynq-7000 xc7z020clg484-1  
**Tool:** Vivado 2025.2, Dynamic Function eXchange (DFX) flow  
**Configurations:** `fx_mono` (original colours) and `fx_invert` (inverted colours) in one reconfigurable region  
**Source of all values:** the final placed-and-routed designs

## 1. Resource Usage

### 1.1 Whole device

| Resource | Original (fx_mono) | Inverted (fx_invert) | Available | Utilization |
|---|---|---|---|---|
| Slice LUTs (total) | 2,097 | 2,091 | 53,200 | 3.94% / 3.93% |
| – LUT as logic | 1,958 | 1,952 | 53,200 | 3.68% / 3.67% |
| – LUT as memory | 139 | 139 | 17,400 | 0.80% |
| Slice registers (FF) | 2,656 | 2,656 | 106,400 | 2.50% |
| Block RAM tiles | 21 | 21 | 140 | 15.00% |
| DSP slices | 0 | 0 | 220 | 0.00% |
| I/O pins | 20 | 20 | 200 | 10.00% |
| Global clock buffers (BUFG) | 3 | 3 | 32 | 9.38% |
| MMCM | 1 | 1 | 4 | 25.00% |

### 1.2 Static modules (identical in both configurations)

| Module | LUTs | FFs | BRAM tiles |
|---|---|---|---|
| AXI DMA | 479 | 734 | 1 |
| AXI control interconnect | 592 | 709 | 0 |
| AXI memory interconnect (to DDR) | 453 | 380 | 0 |
| Stream FIFO (clock-domain crossing) | 97 | 182 | 1 |
| Status / decouple GPIO | 113 | 320 | 0 |
| RLE video decoder | 70 | 32 | 0 |
| Frame store (double buffer + video timing) | 201 | 177 | 19 |

### 1.3 Reconfigurable region

| Parameter | Original (fx_mono) | Inverted (fx_invert) |
|---|---|---|
| LUTs after synthesis | 1 | 1 |
| LUTs in the region after implementation | 47 | 41 |
| Region capacity (LUTs) | 3,200 | 3,200 |
| Region utilization | 1.47% | 1.28% |
| Partial bitstream size | 383 KB | 383 KB |
| Full bitstream size (for comparison) | 4.05 MB | 4.05 MB |

The rise from 1 LUT to 41–47 LUTs is most likely the placeholder logic Vivado adds at the region's boundary pins. This has not been checked in the netlist.

## 2. Delay and Timing

| Parameter | Value |
|---|---|
| Pixel clock | 25.2 MHz (period 39.683 ns) |
| Processor/AXI clock | 100 MHz (period 10.000 ns) |
| Worst setup slack (WNS) | +2.890 ns (met) |
| Worst hold slack (WHS) | +0.019 ns (met) |
| Failing timing endpoints | 0 of 8,058 |
| Critical path data-path delay | 6.884 ns |
| – Logic delay | 2.256 ns (32.8%) |
| – Routing delay | 4.628 ns (67.2%) |
| Critical path location | AXI control interconnect, 100 MHz domain |
| Critical path logic levels | 10 |
| Estimated max frequency, 100 MHz domain | ≈ 140.6 MHz (calculated as 1 / (10 − 2.890) ns) |
| Worst path through effect, original | 12.632 ns (slack +26.895 ns), 6 logic levels |
| Worst path through effect, inverted | 12.703 ns (slack +26.825 ns), 6 logic levels |

The estimated maximum frequency is calculated from the slack, not reported by Vivado.

## 3. Power

Vivado power estimate with default activity (confidence: Medium). The totals are the same for both configurations.

| Component | Power (W) |
|---|---|
| Processing system (PS7, ARM) | 1.533 |
| MMCM (clock generator) | 0.117 |
| Clocks | 0.012 |
| Slice logic | 0.004 |
| Signals | 0.004 |
| Block RAM | < 0.001 |
| I/O | < 0.001 |
| **Dynamic total** | **1.671** |
| Device static | 0.150 |
| **Total on-chip** | **1.822** |
| Junction temperature | 46.0 °C |

The programmable logic accounts for about 0.14 W of the dynamic power; the ARM processing system uses most of the rest.
