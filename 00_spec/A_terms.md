[目錄](SPEC.md) | 上一章: [Chapter 7. System Integration](07_integration.md)

# Appendix A. Terms

這裡整理整份文件用到的名詞和符號, 忘記時可以回來查。

## A.1 容易混淆的名詞

這幾個詞在不同的地方意思不同:

| 名詞 | 意思 | 用在哪裡 |
|---|---|---|
| **Symbol** | **OFDM symbol**: 一次 4 µs 的傳送, 包含 256 個 subcarrier | 第 1 章的 Frame Format, 「資料 symbol」「pilot symbol」 |
| | **符號**: 一根天線在一個 subcarrier 上送的一個複數, 帶 4 bits | 16-PSK, **x** 的每個值 |
| **Layer** | **R** 的一列, 對應一個要解的符號, 共 4 個 | 第 3、4 章 |
| | LDPC 的一組檢查式, 27 條, 共 12 個 | 第 6 章 |
| **Lane** | 處理一半 subcarrier 的電路, 共 2 條 | 第 1 章, 整個系統 |
| | 模組內部重複的電路, 例如 `LLR` 有 16 條, `LDPC_DEC` 有 27 條 | 各章的硬體架構 |
| **Column** | 矩陣的一行, 例如 **H** 有 4 個 | 第 2、3 章 |
| | Codeword 的 27 個 bits, 一個 codeword 有 24 個 | 第 5、6 章 |
| **k** | 整個 symbol 的 subcarrier 編號, 0 到 255 | 第 1 到 3 章 |
| | Lane 裡的 subcarrier 編號, 0 到 121 | `QHY` 和第 4、5 章 |

## A.2 通訊

| 名詞 | 全名 | 意思 | 說明 |
|---|---|---|:---:|
| MIMO | Multiple-Input Multiple-Output | 用多根天線同時送不同的資料 | [1.1](01_input.md#mimo) |
| Baseband | | 還沒有搬到高頻的訊號。這個專案只處理 baseband | |
| Subcarrier | | 把頻寬切成很多份之後的一個小頻道 | [1.1](01_input.md#ofdm) |
| OFDM | Orthogonal Frequency-Division Multiplexing | 用很多個 subcarrier 同時傳送, 避免回音的影響 | [1.1](01_input.md#ofdm) |
| CP | Cyclic Prefix | 每個 OFDM symbol 前面多送的一段, 用來擋掉前一個 symbol 的回音, 並讓自己的回音保持完整 | [1.1](01_input.md#cyclic-prefix) |
| ISI | Inter-Symbol Interference | 前一個符號的回音蓋到下一個符號 | [1.1](01_input.md#cyclic-prefix) |
| ICI | Inter-Carrier Interference | 一個 subcarrier 的能量漏到別的 subcarrier | [1.1](01_input.md#cyclic-prefix) |
| One-tap equalizer | | 每個 subcarrier 只用一個係數就能消除通道的影響 | [1.1](01_input.md#conditions-for-one-tap-equalization) |
| FFT | Fast Fourier Transform | 把混在一起的 subcarrier 分開 | [1.1](01_input.md#ofdm) |
| Pilot | | 內容事先約定好的符號, 用來量通道 | [1.1](01_input.md#pilot) |
| PSK | Phase Shift Keying | 用角度代表 bit 的組合 | [1.1](01_input.md#symbol-and-16-psk) |
| Gray code | | 相鄰的編號只差一個 bit 的編碼 | [1.1](01_input.md#symbol-and-16-psk) |
| SNR | Signal-to-Noise Ratio | 訊號和雜訊的能量比 | [1.1](01_input.md#noise-and-snr) |
| Interpolation | 內插 | 用左右的值推測沒有量到的值 | [2.1](02_che.md#interpolation-and-smoothing) |
| Smoothing | 平滑 | 和鄰居平均, 讓雜訊變小 | [2.1](02_che.md#interpolation-and-smoothing) |
| QRD | QR Decomposition | 把矩陣拆成旋轉和上三角矩陣 | [3.1](03_qrd.md#qr-decomposition) |
| PED | Partial Euclidean Distance | 只加到某個 layer 為止的距離 | [4.1](04_mimo_det.md#distance) |
| ML | Maximum Likelihood | 試過所有組合, 選距離最小的 | [4.2](04_mimo_det.md#performance) |
| LLR | Log-Likelihood Ratio | 一個 bit 是 0 還是 1, 以及有多可信 | [5.1](05_llr.md#llr) |
| Interleaving | | 把 bit 的順序打散 | [5.1](05_llr.md#interleaving) |
| LDPC | Low-Density Parity-Check | 一種更正錯誤的編碼 | [6.1](06_ldpc.md#ldpc-code) |
| Codeword | | 更正碼一次處理的單位, 648 bits | [6.1](06_ldpc.md#ldpc-code) |
| BER | Bit Error Rate | 錯誤的 bit 佔全部的比例 | [4.2](04_mimo_det.md#performance) |
| FER | Frame Error Rate | 還有錯的 codeword 佔全部的比例。這裡的 frame 是 codeword, 不是 80 µs 的 frame | [4.2](04_mimo_det.md#performance) |

## A.3 硬體

| 名詞 | 意思 | 說明 |
|---|---|:---:|
| Fixed-point | 小數點位置固定的數字格式, 例如 S3.5 | [1.2](01_input.md#number-format) |
| LSB | 一個格式的最小間隔 | [1.2](01_input.md#number-format) |
| Saturate | 飽和, 超出範圍時輸出最大或最小值 | [1.2](01_input.md#number-format) |
| Golden | 用來比對的標準答案 | [1.2](01_input.md#allowed-error) |
| CORDIC | 只用移位和加法計算旋轉的方法 | [3.2](03_qrd.md#cordic) |
| PE | Processing Element, systolic array 的一個單元 | [3.2](03_qrd.md#hardware-architecture) |
| Systolic array | 很多個相同的單元排在一起, 資料依序傳過去 | [3.2](03_qrd.md#hardware-architecture) |
| Pipeline | 把工作切成幾級, 前一筆還沒做完就開始下一筆 | [7.1](07_integration.md#throughput-and-latency) |
| Throughput, latency | 每單位時間做幾筆, 一筆要多久 | [7.1](07_integration.md#throughput-and-latency) |
| Lap | Best-First 走一圈, 得到一組完整的答案 | [4.1](04_mimo_det.md#best-first-search) |
| Slot | `MIMO_DET` 裡一筆資料的位置, 共 4 個 | [4.2](04_mimo_det.md#hardware-architecture) |
| Iteration | LDPC 把 12 個 layer 都算過一次 | [6.2](06_ldpc.md#layered-decoding) |
| Single-port SRAM | 一個 cycle 只能讀一格或寫一格的 memory | [2.2](02_che.md#hardware-architecture) |
| FIFO | 先進先出的 memory | [7.1](07_integration.md#flow-control) |
| Clock domain | 用同一個 clock 的電路 | [7.1](07_integration.md#clock-domain) |

## A.4 符號

| 符號 | 意思 | 大小 |
|---|---|---|
| **x** | TX 送出的 4 個符號 | 4 x 1 |
| **y** | 4 根 RX 天線收到的值 | 4 x 1 |
| **H** | 通道, 第 i 列第 j 個是 TX 天線 j 到 RX 天線 i | 4 x 4 |
| **n** | 雜訊 | 4 x 1 |
| **Q**, **R** | **H** 的 QR decomposition | 4 x 4 |
| **Q**<sup>H</sup> | **Q** 的共軛轉置: 行列互換, 再把虛部變號 | 4 x 4 |
| ỹ | **Q**<sup>H</sup>**y** | 4 x 1 |
| X, Y | Pilot 送出和收到的值 | 1 個複數 |
| g, s, h | `CHE` 三個步驟的結果 | 1 個複數 |
| σ² | 一根 RX 天線的雜訊的平均能量 | |
| d | 距離 | |

複數的共軛是把虛部變號, 例如 3 + 4j 的共軛是 3 - 4j。粗體大寫是矩陣, 粗體小寫是向量。
