# 4x4 MIMO-OFDM Baseband Receiver

This repository contains the hardware design of a 4x4 MIMO-OFDM baseband receiver. The design covers the receive path from the FFT output to the decoded information bits. It includes the specification, a floating-point model in Python, the fixed-point analysis, and the Verilog RTL with testbenches.

<div align="center">

![System architecture](00_spec/fig/system.svg)

</div>

## System Specifications

| Item | Specification |
|---|---|
| Antennas | 4 TX x 4 RX |
| Modulation | 16-PSK |
| Bandwidth | 80 MHz |
| FFT size | 256 |
| Data subcarriers | 244 |
| OFDM symbol | 4 µs, including a 0.8 µs cyclic prefix |
| Frame | 4 pilot symbols and 16 data symbols, 80 µs |
| Channel code | IEEE 802.11n LDPC, 648 bits, rate 1/2 |
| Information data rate | 388.8 Mbps |
| Target frame error rate (FER) | At most 1% of the codewords at SNR = 16.5 dB |
| Target latency | At most 12 µs from the end of a data symbol to its last information bit |
| Clock frequencies | 400 MHz, 800 MHz, and 1.6 GHz |

The bandwidth and symbol timing follow the 80 MHz mode of IEEE 802.11ac. The design is not compatible with IEEE 802.11ac.

## Modules

| Module | Function | Clock |
|---|---|---|
| `CHE` | Channel estimation from the pilot symbols | 400 MHz |
| `QRD` | QR decomposition of the channel matrix | 800 MHz |
| `QHY` | Multiplication of the received vector by **Q**<sup>H</sup> | 1.6 GHz |
| `MIMO_DET` | Best-first search for the transmitted symbols | 1.6 GHz |
| `LLR` | Calculation of the log-likelihood ratio of each bit | 1.6 GHz |
| `DEINTER` | Deinterleaving | 400 MHz, input at 1.6 GHz |
| `LDPC_DEC` | Layered min-sum LDPC decoding | 1.6 GHz, input at 400 MHz |
| `MIMO_RX` | Top module | All three clocks |

`CHE` and `QRD` are shared. The modules from `QHY` to `LDPC_DEC` are instantiated twice, and each of the two lanes processes half of the subcarriers.

## Repository Structure

| Directory | Contents |
|---|---|
| [`00_spec`](00_spec/SPEC.md) | Specification and figures. [`SPEC.md`](00_spec/SPEC.md) is the table of contents. The text is in Traditional Chinese |
| [`01_sw`](01_sw) | Floating-point model: receiver algorithms (`models`), simulations (`run`), and generation of the RTL test inputs (`gen`) |
| [`02_fxp`](02_fxp) | Fixed-point analysis: bit-true models (`fxp_models`) and word-length simulations (`run`) |
| [`03_hw`](03_hw) | RTL and testbenches, one directory per module |
| [`08_drawio`](08_drawio) | Editable block diagrams |
| [`09_html`](09_html) | Animation of the `QRD` systolic array (`QRD.html`), opened in a web browser |

Each module directory in `03_hw` has the same structure:

| Directory | Contents |
|---|---|
| `00_TESTBED` | Testbench (`TESTBED.sv`, `PATTERN.sv`) and test inputs (`src`) |
| `01_RTL` | RTL source files, file list, and RTL simulation script |
| `02_SYN` | File list and run script for synthesis |
| `03_GATE` | Run script for gate-level simulation |

Files related to the process technology are not included.
