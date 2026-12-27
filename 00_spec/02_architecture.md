[目錄](SPEC.md) | 上一章: [Chapter 1. System Model](01_system_model.md) | 下一章: [Chapter 3. Channel Estimation](03_che.md)

# Chapter 2. System Architecture

本章定義接收機 `MIMO_RX` 的硬體架構: 模組的劃分、時間限制、資料的處理單位, 以及所有模組共用的規則。[第 1 章](01_system_model.md)定義的 **y**(k) 是輸入, information bits 是輸出。第 3 到 7 章依照資料的處理順序, 分別說明各模組的設計。

## 2.1 System Flow

系統架構如 Fig. 2-1 所示。虛線框內的 `MIMO_RX` 是本設計的硬體範圍, 輸入是 FFT 的輸出。虛線框外不包含在硬體內: TX 和通道由 Python 模型產生, 同步、移除 CP 和 FFT 假設由前端完成。線上的數字 4 代表 4 根天線, 72 是一個 **y**(k) 的 bit 數。

`MIMO_RX` 內的顏色代表功能: 橘色處理 pilot, 每個 frame 運算一次; 藍色由資料求出 **x** 和每個 bit 的可信程度; 綠色還原 information bits; 紫色是 memory。

<div align="center">

![Fig. 2-1](fig/system.svg)

**Fig. 2-1** 系統架構

</div>

Pilot 的處理流程:

1. `CHE` (Channel Estimation) 以 pilot 估計每個 subcarrier 的 **H**, 存入 **H memory**。
2. `QRD` (QR Decomposition) 將 **H** 分解為兩個矩陣 **Q** 和 **R** 的乘積, 存入 **QR memory**。分解之後, 4 個未知的符號可以逐一求解, 原理見[第 4 章](04_qrd.md)。

資料的處理流程:

1. `QHY` 計算 **Q**<sup>H</sup>**y**, 其中 **Q**<sup>H</sup> 是 **Q** 的共軛轉置。
2. `MIMO_DET` (MIMO Detector) 搜尋最可能的 **x**, 並計算各候選答案與接收值的距離。
3. `LLR` (Log-Likelihood Ratio) 由距離計算每個 bit 的可信程度, 這個數值也稱為 LLR。
4. `DEINTER` (Deinterleaver) 進行 [1.9](01_system_model.md#19-interleaving) 的 deinterleaving, 還原 codeword 的 bit 順序。
5. `LDPC_DEC` (LDPC Decoder) 更正錯誤, 輸出 information bits。

## 2.2 Throughput, Latency and Clock

處理速度以兩個量描述:

- **Throughput** (吞吐量): 單位時間內完成的資料數量。
- **Latency** (延遲): 一筆資料從輸入到輸出所經過的時間。

兩者可以分別設計。假設一項運算分為兩個步驟, 各需 4 µs, 並且各有獨立的電路。一筆資料的 latency 是 8 µs。第一筆資料進行第二個步驟時, 第二筆資料可以開始第一個步驟, 因此每 4 µs 完成一筆。這種將運算分段、各段同時處理不同資料的方法稱為 **pipeline**, 其中的一段稱為一**級** (stage)。

`MIMO_RX` 在兩個層次使用 pipeline: 各模組同時處理不同的資料; 模組內部以 register 將運算分為數級, 以縮短每個 cycle 內的運算時間, 提高 clock 的頻率。

**時間限制**: [Frame 格式](01_system_model.md#18-frame-format)規定每 4 µs 輸入一個 OFDM symbol, 且輸入無法暫停。因此每個模組平均必須在 4 µs 內完成一個 symbol 的運算, 否則未處理的資料持續累積, 最後遺失。這是對 throughput 的要求。Latency 只影響輸出的時間, 可以大於 4 µs。

**Clock**: 各模組的運算量不同, 因此使用三種 clock。頻率較低的 clock 較容易合成, 耗電也較低, 因此只有運算量大的模組使用較高的頻率:

| Clock | Period | 4 µs 的 cycle 數 | 使用的部分 |
|---|:---:|:---:|---|
| `clk`, 400 MHz | 2.5 ns | 1600 | 輸入、`CHE`、`DEINTER`、模組之間的 SRAM |
| `clk_2x`, 800 MHz | 1.25 ns | 3200 | `QRD` |
| `clk_4x`, 1.6 GHz | 0.625 ns | 6400 | `QHY`、FIFO、`MIMO_DET`、`LLR`、`LDPC_DEC` 和輸出 |

400 MHz 是取樣速率 80 MHz 的 5 倍。三個 clock 由同一個來源產生, 不同 clock 之間傳遞資料的方法見 [8.2](08_integration.md#clock-domain-crossing)。

**資料的傳遞**: 模組之間以 `valid` 表示資料有效。`valid` 為 high 的 cycle, 接收端取得一筆資料。部分介面另有 `ready`, 由接收端輸出, 表示可以接收; `valid` 和 `ready` 都是 high 的 cycle 才完成一次傳遞。

## 2.3 Two Lanes

`MIMO_DET` 和 `LDPC_DEC` 是運算量最大的兩個模組。4 µs 在 1.6 GHz 下是 6400 cycles, 而一個資料 symbol 有 244 個 subcarrier 和 6 個 codeword。只有一份電路時, 每個 subcarrier 可用 6400 / 244 = 26.2 cycles, 每個 codeword 可用 6400 / 6 = 1066 cycles, 都低於所需的 cycle 數:

| 模組 | 一份電路時可用的 cycles | 兩份電路時可用的 cycles | 需要的 cycles |
|---|:---:|:---:|:---:|
| `MIMO_DET`, 每個 subcarrier | 26.2 | 52.5 | 最慢的 frame 平均 39.9 ([5.2](05_mimo_det.md#hardware-architecture)) |
| `LDPC_DEC`, 每個 codeword | 1066 | 2133 | 最久 1651 ([7.2](07_ldpc.md#hardware-architecture)) |

因此本設計將資料平均分配到兩條相同的 **lane**: **偶數** subcarrier 由 lane 0 處理, **奇數**由 lane 1 處理。每條 lane 有各自的 y memory、`QHY`、FIFO、`MIMO_DET`、`LLR`、`DEINTER`、`LDPC_DEC` 和 QR memory。`CHE`、H memory 和 `QRD` 每個 frame 只運算一次, 由兩條 lane 共用。

每條 lane 在每個資料 symbol 處理 **122 個** subcarrier 和 **3 個** codeword。Lane 內的 subcarrier 編號是 0 到 121, 與 k 的關係見 [1.8](01_system_model.md#capacity-of-a-data-symbol)。`QHY` 及其後的模組都以**一條 lane** 描述, 其 subcarrier 編號是 lane 內的編號。

## 2.4 Processing Units

[第 1 章](01_system_model.md#18-frame-format)定義的四種單位關係如下:

```
frame (80 µs)         = 4 pilot symbols + 16 data symbols
data symbol (4 µs)    = 2 lanes x 122 subcarriers = 2 lanes x 3 codewords
subcarrier, 1 symbol  = 4 antennas x 4 bits = 16 bits
codeword              = 648 bits -> 324 information bits
```

Subcarrier 和 codeword 是對同一組 bits 的兩種劃分, 彼此沒有包含關係。經過 interleaving 之後, 一個 subcarrier 的 16 bits 來自不同的 codeword。

各模組的處理單位如下表所示。每次輸入和輸出是指 `in_valid` 或 `out_valid` 為 high 的一個 cycle:

| 模組 | 每次輸入 | 每次輸出 | 完整的處理單位 |
|---|---|---|---|
| `CHE` | 一個 pilot 的 **y**(k), 72 bits | **H**(k) 的一個 column, 72 bits | 一個 pilot symbol, 輸出 255 個 column |
| `QRD` | **H**(k) 的一個 column, 72 bits | **R**(k) 或 **Q**<sup>H</sup>(k) 的一個 column, 72 bits | 一個 k, 輸入 4 次、輸出 8 次, 每 16 cycles 一個 |
| `QHY` | **Q**<sup>H</sup>(k) 的一個 column 和 **y**(k), 144 bits | 一個 k 的 **Q**<sup>H</sup>**y**, 80 bits | 一個 k, 輸入 4 次、輸出 1 次, 每 16 cycles 一個 |
| `MIMO_DET` | 一個 k 的 **Q**<sup>H</sup>**y** 和 **R**, 224 bits | 一個 k 的答案和 17 個距離, 135 bits | 一個 k, 時間不固定, SNR = 16 dB 時平均 25.8 cycles |
| `LLR` | `MIMO_DET` 的一次輸出, 135 bits | 一個 k 的 16 個 LLR, 80 bits | 一個 k, 每個 cycle 可接收一個 |
| `DEINTER` | 一個 k 的 16 個 LLR, 80 bits | 一個 codeword 的 27 個 LLR, 135 bits | 一個 symbol, 輸入 122 次、輸出 3 x 24 次 |
| `LDPC_DEC` | 27 個 LLR, 135 bits | 27 個 information bits | 一個 codeword, 輸入 24 次、輸出 12 次, 最久 1651 cycles |

表中的 bit 數不包含編號和控制訊號, cycle 數以各模組的 clock 計算。`QHY` 及其後的模組以一條 lane 計算。

依處理單位, 各模組分為三類:

1. **以 frame 為單位**: `CHE` 和 `QRD` 在每個 frame 計算一次 **H**、**Q** 和 **R**, 供 16 個資料 symbol 使用。
2. **以 subcarrier 為單位**: `QHY`、`MIMO_DET` 和 `LLR` 對每個 subcarrier 獨立運算, 不需要等待其他 subcarrier。
3. **以 symbol 和 codeword 為單位**: 一個 codeword 的 bits 分散在多個 subcarrier, 因此 `DEINTER` 接收一個完整的 symbol 之後, 才能還原 codeword 的順序, 再由 `LDPC_DEC` 逐一解碼。

`QHY` 及其後的模組不需要 frame 的資訊。Frame 的起點用於區分 pilot symbol 和資料 symbol, 以及更新 **H** 和雜訊能量。

## 2.5 Memory

處理單位不同的模組之間需要暫存資料。本設計使用三種儲存電路:

- **Register**: 由 flip-flop 組成, 每個 cycle 可以同時讀寫所有內容, 每個 bit 的面積最大。
- **SRAM**: 每個 bit 的面積較小, 但是每個 cycle 只能存取一個位址, 一個位址儲存的資料稱為一**格** (word)。本設計使用 **single-port** SRAM, 每個 cycle 只能進行一次讀取或一次寫入。
- **FIFO** (First In First Out): 依照寫入的順序讀出, 用於暫存等待處理的資料。

模組之間的 memory 都位於 `MIMO_RX`, 如下表所示。LLR memory 位於 `DEINTER` 內部, 因此未列於 Fig. 2-1。

| Memory | 用途 | 大小 | 說明 |
|---|---|---:|---|
| **H memory** | 一個 pilot symbol 只產生 **H** 的一個 column, 需要暫存到 4 個 column 齊全 | 73440 bits | [3.2](03_che.md#h-memory) |
| **QR memory** | 每個 frame 只計算一次, 供 16 個資料 symbol 重複使用 | 110160 bits, 兩條 lane 各一半 | [4.2](04_qrd.md#qr-memory) |
| **y memory** | FIFO 已滿時, 暫存尚未處理的 **y** | 每條 lane 16 筆 x 72 bits = 1152 bits | [4.3](04_qrd.md#y-memory) |
| **FIFO** | `MIMO_DET` 每筆的處理時間不固定, 暫存等待處理的資料 | 每條 lane 32 筆 x 87 bits = 2784 bits | [5.2](05_mimo_det.md#input-fifo) |
| **LLR memory** | 暫存一個完整的 symbol, 以便改變讀出的順序 | 每條 lane 2 x 1944 個 x 5 bits = 19440 bits | [6.3](06_llr.md#architecture-of-deinter) |

FIFO 的每一筆包含 `QHY` 的輸出 (80 bits) 和 subcarrier 編號 (7 bits)。**R** 不存入 FIFO, 在該筆資料被處理時才由 QR memory 讀出。`LDPC_DEC` 內部的 memory 見 [7.2](07_ldpc.md#memory)。

## 2.6 Number Format

硬體以固定的 bit 數和固定的小數點位置表示實數, 稱為 **fixed-point**。以浮點數計算的模型稱為**浮點模型**, 作為比較的基準。本文件的格式表示法如下:

- **S3.5**: 有號數 (signed, two's complement), 3 個整數 bits, 5 個小數 bits, 加上 sign bit 共 **9 bits**。
- **U1.6**: 無號數 (unsigned), 1 個整數 bit, 6 個小數 bits, 共 **7 bits**。

相鄰兩個可表示值的間隔稱為 1 個 **LSB** (Least Significant Bit)。例如 S3.5 的 1 LSB 是 1/32。硬體儲存的是整數, 代表的值是該整數乘以 1 LSB:

| 原始值 | 乘以 32 | 捨入後的整數 | 儲存的 bits | 代表的值 | 誤差 |
|:---:|:---:|:---:|:---:|:---:|:---:|
| 1.3 | 41.6 | 42 | `000101010` | 1.3125 | 0.4 LSB |
| -1.3 | -41.6 | -42 | `111010110` | -1.3125 | 0.4 LSB |

捨入到最接近的整數時, 誤差不超過 0.5 LSB。增加小數 bits 可以降低誤差, 但是會增加加法器、乘法器和 memory 的面積。位寬的選擇是誤差和面積之間的取捨。

模組之間的訊號格式如下, 複數的實部和虛部各使用一個值:

| 訊號 | 格式 | Bits | 1 LSB | 範圍 |
|---|:---:|:---:|:---:|:---:|
| **y** | S3.5 | 9 | 1/32 | -8 ≤ v < 8 |
| **H** | S2.6 | 9 | 1/64 | -4 ≤ v < 4 |
| **R** | S2.6 | 9 | 1/64 | -4 ≤ v < 4 |
| **Q**<sup>H</sup> | S0.8 | 9 | 1/256 | -1 ≤ v < 1 |
| **Q**<sup>H</sup>**y** | S3.6 | 10 | 1/64 | -8 ≤ v < 8 |
| `MIMO_DET` 輸出的距離 | U1.6 | 7 | 1/64 | 0 ≤ v < 2 |
| LLR | S3.1 | 5 | 1/2 | -7.5 ≤ v ≤ 7.5 |

上述格式由 Python 模擬決定, 方法和結果見各章的 Word Length, 程式位於 `02_fxp`。各章的位寬模擬在頻寬 40 MHz 的初期規格下進行。改為 80 MHz 之後, 每個 subcarrier 的訊號特性相同, 因此沿用這些格式, 並以整個系統的模擬重新確認 (見 [8.3](08_integration.md#83-system-targets-and-results))。

輸出值超出格式的範圍時必須**飽和** (saturate), 即輸出範圍內最接近的值, 不可直接捨棄高位的 bits。例如以 S3.5 表示 9.0, 飽和的結果是 7.97 (255 / 32)。若直接捨棄高位, 結果是 **-7.0**, 大小和正負號都不正確。

上述範圍的前提是每根 TX 天線的符號能量為 1, 且 **H** 每個值的平均能量為 1。本設計假設前端電路已將訊號調整到此大小。

**Port 的表示法**: 複數分為 `_re` (實部) 和 `_im` (虛部) 兩個 port。表格中的 `in_y_re [0:3]`、9 x 4 代表 4 個 9-bit 的值。RTL 以 Verilog 撰寫, port 不支援 array, 因此多個值合併為一條 bus, index 0 位於最低的 bits:

```verilog
input [35:0] in_y_re, // in_y_re [i] = in_y_re[9*i +: 9]
input [35:0] in_y_im,
```

具有兩個 index 的 port 採用相同的規則, 例如 `LLR` 的 `out_llr [i][b]` 是 `out_llr[5*(4*i + b) +: 5]`。內文和圖中以 `in_y` 合稱 `in_y_re` 和 `in_y_im`, 其他訊號相同。

## 2.7 Allowed Error

RTL 的輸出不需要與 Python 模型的每個 bit 相同, 但是誤差必須在規定的範圍內, 模組內部的算法和位寬不受限制。比較的標準稱為 **golden**, 由 Python 的浮點模型 (`01_sw/models`) 定義。測試環境如 Fig. 2-2 所示。

<div align="center">

![Fig. 2-2](fig/block.svg)

**Fig. 2-2** 測試環境

</div>

各模組分別測試, 步驟如下:

1. 以前一個模組的 golden 結果作為輸入, 並捨入為輸入的格式。RTL 和浮點模型使用相同的輸入。
2. 浮點模型的輸出限制在輸出格式的範圍內, 不進行捨入。
3. RTL 的輸出減去 golden, 再除以輸出格式的 1 LSB, 得到每個實數的誤差。實部和虛部分別計算。

誤差的規定包含兩個數值:

- **最大誤差**: 所有輸出中, 誤差絕對值最大的一個。
- **平均誤差**: 所有輸出的誤差絕對值的平均。

即使內部的計算沒有誤差, 輸出仍然需要捨入一次。捨入誤差的絕對值均勻分布在 0 到 0.5 LSB 之間, 最大值是 0.5 LSB, 平均值是 0.25 LSB。規定的上限不低於這兩個值, 其餘的部分是模組內部計算的容許誤差。測試資料的 SNR 是 16 dB, 至少 30000 個 subcarrier **(待定)**。

`MIMO_DET` 和 `LDPC_DEC` 的輸出是搜尋和判斷的結果, 不適合逐值比較, 其規則分別定義於 [5.4](05_mimo_det.md#54-specifications) 和 [7.4](07_ldpc.md#74-specifications)。

## 2.8 Top Module Interface

本節定義 `MIMO_RX` 的輸入和輸出。

### Input

每個 frame 開始時, `in_start` 與第一個 y(0) 同時為 high, 長度一個 cycle。硬體由此開始計數 symbol: 第 0 到 3 個是 pilot symbol, 第 4 到 19 個是資料 symbol。

`in_valid` 為 high 時, 硬體由 `in_y` 接收一個 **y**(k), 包含 4 根天線的值, `in_k` 是其 subcarrier 編號。每個 symbol 依序輸入 y(0) 到 y(255), 共 256 筆。其中 y(255) 不使用, 原因見 [1.6](01_system_model.md#16-pilot)。

FFT 每 12.5 ns 接收一個 sample, 因此輸出的平均間隔不小於 12.5 ns。輸入使用 400 MHz 的 clock, 12.5 ns 是 **5 cycles**, 因此相鄰兩筆 `in_valid` 至少間隔 5 cycles。一個 symbol 是 4 µs = 1600 cycles, 256 筆至少需要 256 x 5 = 1280 cycles, 其餘的 320 cycles 對應到 CP 的時間, 沒有新的資料。

輸入介面沒有 `ready`, 硬體**無法要求 FFT 暫停**。

`in_margin` 和 `in_inv_n0` 是由雜訊能量 σ² 計算的兩個參數, 由外部輸入, 每個 frame 更新一次。`MIMO_DET` 以 2σ² 決定搜尋停止的條件, `LLR` 以 1/σ² 計算可信程度。SNR = 16 dB 時:

- `in_margin` = 2σ² = 0.201, 格式是 U1.6, 1 LSB 是 1/64, 0.201 x 64 = 12.9, 輸入值是 **13**。
- `in_inv_n0` = 1/σ² = 9.95, 格式是 U5.0, 只有整數, 輸入值是 **10**。

### Output

輸出是 LDPC 解碼後的 information bits。兩條 lane 各有一組輸出, 直接來自該 lane 的 `LDPC_DEC`。

一個 codeword 有 324 個 information bits, 每個 cycle 輸出 27 個, 連續輸出 12 個 cycles。`out_ok` 表示該 codeword 的檢查式是否全部成立, 檢查式的定義見 [7.1](07_ldpc.md#ldpc-code)。未全部成立時, codeword 至少包含一個錯誤的 bit, 上層協定通常會要求重傳。

## 2.9 I/O Specification

| Signal name | Direction | Bit width | Definition |
|---|---|:---:|---|
| `clk` | input | 1 | 400 MHz clock, 所有 `in_` 訊號使用. |
| `clk_2x` | input | 1 | 800 MHz clock. |
| `clk_4x` | input | 1 | 1.6 GHz clock, 所有 `out_` 訊號使用. |
| `rst_n` | input | 1 | Asynchronous active-low reset. |
| `in_start` | input | 1 | 每個 frame 的第一個 y(0) 為 high. |
| `in_valid` | input | 1 | `in_k` 和 `in_y` 有效時為 high. |
| `in_k` | input | 8 | Subcarrier 編號, 範圍 [0, 255]. |
| `in_y_re [0:3]` | input | 9 x 4 | y(k) 的實部, index 是 RX 天線編號, S3.5. |
| `in_y_im [0:3]` | input | 9 x 4 | y(k) 的虛部, S3.5. |
| `in_margin` | input | 7 | 2σ², U1.6, 見[第 5 章](05_mimo_det.md#second-distance). |
| `in_inv_n0` | input | 5 | 1 / σ², U5.0, 見[第 6 章](06_llr.md#calculation). |
| `out_valid [0:1]` | output | 1 x 2 | 同一條 lane 的其他 output 有效時為 high。Index 是 lane 編號, 以下三個訊號相同. |
| `out_cw [0:1]` | output | 2 x 2 | Codeword 在 lane 內的編號, 範圍 [0, 2]. |
| `out_bits [0:1]` | output | 27 x 2 | Information bits, 一個 codeword 分 12 次輸出. |
| `out_ok [0:1]` | output | 1 x 2 | 該 codeword 的檢查式全部成立時為 high. |

## 2.10 Specifications

1. Top module name: `MIMO_RX`。
2. Reset 是 **asynchronous**、**active-low**。Reset 後所有輸出必須為 **0**。`rst_n` 可以在任何時間變為 high, 其後至少 **4 個 `clk` cycles** 才能輸入第一筆資料 (見 [8.2](08_integration.md#clock-domain))。
3. `in_start` 只在每個 frame 的第一個 y(0) 為 high, 長度 **1 cycle**, 此時 `in_valid` 也是 high。
4. `in_valid` 為 low 時, `in_k` 和 `in_y` 是 **unknown**, 不可使用。
5. 每個 symbol 的 `in_valid` 為 high 共 **256 cycles**, `in_k` 依序為 0 到 255。
6. 相鄰兩筆 `in_valid` 至少間隔 **5 cycles**, 間隔可以不固定, 但是 256 筆必須在下一個 symbol 開始前輸入完畢。
7. `in_k` = **255** 的 `in_y` 不可影響輸出結果。
8. 相鄰兩個 symbol 的 y(0) 間隔 **4 µs**, 相鄰的 frame 之間沒有額外的間隔。
9. 沒有 `in_ready` 訊號。硬體平均每 **4 µs** 必須處理完一個 symbol, 連續輸入多個 frame 時**不可遺失資料**。
10. `in_margin` 和 `in_inv_n0` 只在每個 frame 的第一個**資料** y(0) 有效, 硬體在該 cycle 儲存, 並用於整個 frame。其他時間是 **unknown**。
11. 三個 clock 由同一個來源產生, `clk` 的 rising edge 必須與另外兩個 clock 的 rising edge 對齊。
12. 輸出的順序見 [7.4](07_ldpc.md#74-specifications), 輸出的時間見 [8.3](08_integration.md#83-system-targets-and-results)。兩條 lane 各自依照 `LDPC_DEC` 的規則輸出, 彼此不等待。

## 2.11 Sample Waveform

一個 frame 的開頭如 Fig. 2-3 所示, 以最小間隔輸入, 每 5 cycles 一筆。斜線代表 unknown, 灰色的 255 不使用。

<div align="center">

![Fig. 2-3](fig/input_wave.svg)

**Fig. 2-3** 每 5 cycles 一筆的輸入

</div>

相鄰兩筆的間隔可以大於 5 cycles, 硬體必須正確接收 (規則 6), 如 Fig. 2-4 所示。

<div align="center">

![Fig. 2-4](fig/input_wave_gap.svg)

**Fig. 2-4** 間隔不固定的輸入

</div>

## 2.12 Note

待定的項目:

| 項目 | 目前的建議 | 說明 |
|---|---|---|
| 測試資料的數量 | 至少 30000 個 subcarrier | 數量不足時, 平均誤差的統計不穩定 |
| 雜訊的能量 σ² | `in_margin` 和 `in_inv_n0` 由外部提供 | 後續可改為在硬體內以 pilot 估計 |
| Clock | 400、800 和 1600 MHz | 400 MHz 是取樣速率 80 MHz 的 5 倍, 三個 clock 由同一個來源產生。合成後符合, 尚未進行 layout |

---

[目錄](SPEC.md) | 上一章: [Chapter 1. System Model](01_system_model.md) | 下一章: [Chapter 3. Channel Estimation](03_che.md)
