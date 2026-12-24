[目錄](SPEC.md) | 下一章: [Chapter 2. Channel Estimation](02_che.md)

# Chapter 1. Input Interface

這章說明資料怎麼進到我們的硬體: 每個 cycle 收到什麼、照什麼順序、多久收一次。

## 1.1 Preliminary

### MIMO

MIMO (Multiple-Input Multiple-Output) 用多根天線同時送出不同的資料, 讓同樣的頻寬傳更多 bit。我們的系統是 4x4, 也就是 4 根 TX 天線和 4 根 RX 天線。

4 根 TX 天線同時送出 x0 到 x3, 訊號在空中會混在一起。如 Fig. 1-1 所示, 每根 RX 天線收到的都是 4 個符號的混合。圖中用 y0 當例子, 4 種顏色各代表一根 TX 天線送到 RX 天線 0 的訊號。

<div align="center">

![Fig. 1-1](fig/mimo.svg)

**Fig. 1-1** 4x4 MIMO 通道

</div>

以 y0 為例, h 是每條路徑的增益 (複數), n 是雜訊:

```math
y_0 = h_{00}x_0 + h_{01}x_1 + h_{02}x_2 + h_{03}x_3 + n_0
```

4 根 RX 天線各有一條這樣的式子, 合起來寫成矩陣:

```math
\mathbf{y} = \mathbf{H}\mathbf{x} + \mathbf{n}
```

接收機的工作就是從 **y** 反推出 **x**。未知數有 4 個, 所以一定要湊齊 4 根天線的值才能解。

### Bandwidth

無線訊號會佔用一段頻率範圍, 這段範圍的寬度叫做**頻寬** (bandwidth)。例如 Wi-Fi 的一個 40 MHz 頻道, 佔用的是 5170 MHz 到 5210 MHz。頻寬越大, 每秒能傳的資料越多。

我們的頻寬是 **40 MHz**, 參考 IEEE 802.11n (Wi-Fi 4)。802.11n 有 20 MHz 和 40 MHz 兩種模式, 其中 40 MHz 模式用 128 點的 FFT, 和我們的設計相同。我們只參考它的頻寬和時間參數, 並不相容, 例如我們用的是 16-PSK。

頻寬也決定了取樣的速度。要完整記錄 40 MHz 的 baseband 訊號, 每秒要取 40M 個複數 sample, 也就是每 **25 ns** 一個。

> **Note**: 40 MHz 是訊號的取樣速度, 不是硬體的 clock。硬體的 clock 是另外決定的, 可以快很多。

### OFDM

無線訊號會經過不同長度的路徑, 先後到達接收端, 造成回音。OFDM (Orthogonal Frequency-Division Multiplexing) 把 40 MHz 的頻寬切成 128 個很窄的小頻道來處理這個問題, 每個小頻道叫做一個 **subcarrier**, 寬度是 40 MHz / 128 = 312.5 kHz。在每個 subcarrier 裡, 通道只是一個 4x4 矩陣, 所以上面的式子對每個 subcarrier k 都成立:

```math
\mathbf{y}(k) = \mathbf{H}(k)\,\mathbf{x}(k) + \mathbf{n}(k), \qquad k = 0, 1, \dots, 126
```

k 只到 126, 因為最後的 subcarrier 127 不使用, 下面的 Pilot 會說明。

TX 一次送出 128 個 sample, 前面再加 32 個 sample 的 CP (Cyclic Prefix), 用來擋掉前一次傳送的回音。這 160 個 sample 合起來是一個 **OFDM symbol**, 長度是:

```math
T_{sym} = \frac{128 + 32}{40\ \text{MHz}} = 4\ \mu s
```

這些參數整理如下:

| 參數 | 數值 | 來源 |
|---|---|---|
| Bandwidth | 40 MHz | 參考 802.11n 的 40 MHz 模式 |
| Sample 間隔 | 25 ns | 1 / 40 MHz |
| FFT 點數 | 128 | 參考 802.11n 的 40 MHz 模式 |
| Subcarrier 寬度 | 312.5 kHz | 40 MHz / 128 |
| 資料部分的長度 | 3.2 µs | 128 x 25 ns |
| CP 長度 | 0.8 µs | 32 x 25 ns |
| OFDM symbol 長度 | 4 µs | 3.2 µs + 0.8 µs |

RX 的每根天線各自去掉 CP, 再做 128 點的 FFT, 就會得到 128 個 subcarrier 的值。4 根天線排在一起是一張 4 x 128 的表, 如 Fig. 1-2 所示。表中的一個 column 就是一個 y(k), 也就是我們的硬體在**一個 cycle** 收到的資料。

<div align="center">

![Fig. 1-2](fig/ofdm.svg)

**Fig. 1-2** 4 根天線的 FFT 輸出

</div>

### Pilot

要從 **y** 解出 **x**, 必須先知道 **H**。但是 **H** 由環境決定, 例如天線的位置和牆壁的反射, RX 事先不會知道, 只能自己量。

量的方法是, TX 在傳資料之前, 先送一些**內容事先約定好的符號**, 叫做 **pilot**。Pilot 的值寫在規格裡, TX 和 RX 都知道, 所以它不帶任何資料, 唯一的用途是讓 RX 算出 **H**。

舉一個簡單的例子, 只有 1 根天線, 而且沒有雜訊:

1. 約定 pilot 的值是 2。TX 送出 2, RX 收到 1。
2. RX 知道原本是 2, 所以通道把訊號變成 1 / 2 = **0.5 倍**, 也就是 h = 0.5。
3. 接著 TX 送出資料, RX 收到 -0.5。
4. RX 用剛才算出的 h 還原: x = -0.5 / 0.5 = **-1**。

Pilot 和資料的差別:

| | Pilot | 資料 |
|---|---|---|
| 內容 | 事先約定, RX 知道 | RX 不知道 |
| Information bits | 沒有 | 有 |
| 用途 | 算出 **H** | 傳送 bit |

用來送 pilot 的 OFDM symbol 叫做 **pilot symbol**, 用來送資料的叫做**資料 symbol**。實際的系統有 4 根天線和雜訊, 完整的做法在[第 2 章](02_che.md)說明。

Pilot symbol 裡只有**偶數**的 subcarrier 放 pilot。相鄰 subcarrier 的通道很接近, 所以奇數 subcarrier 的通道可以用左右兩邊的平均得到, 例如 125 的通道是 124 和 126 的平均。最後的 127 左邊有 126, 右邊卻沒有 pilot, 沒辦法平均, 也就得不到通道。沒有通道就解不出資料, 所以 **subcarrier 127 不使用**, 資料只放在 0 到 126, 共 127 個 subcarrier。

## 1.2 Design Description

### System Flow

Fig. 1-3 是整個系統。虛線框內的 `MIMO_RX` 是我們要做的硬體, 從 FFT 的輸出開始。虛線框外不用做成硬體: TX 和通道由 Python 產生, 同步、去 CP、FFT 假設前面已經完成。線上的數字 4 代表 4 根天線, 72 是一個 y(k) 的 bit 數。

`MIMO_RX` 裡的顏色代表功能: 橘色處理 pilot, 每個 frame 算一次; 藍色從資料中解出 **x** 和 LLR; 綠色把 LLR 還原成 information bits。

<div align="center">

![Fig. 1-3](fig/system.svg)

**Fig. 1-3** 系統架構

</div>

收到 pilot 時:

1. **CHE** (Channel Estimation) 用 pilot 算出每個 subcarrier 的 **H**。
2. **QRD** 把 **H** 分解成 **Q** 和 **R**, 存起來給後面的資料用。

收到資料時:

1. **y** 先乘上 **Q** 的共軛轉置 (**Q**<sup>H</sup>**y**), 讓後面的搜尋變簡單。
2. **Best-First** 找出最可能的 **x**, **LLR** 算出每個 bit 有多可信。
3. **Deinterleaver** 還原 bit 的順序, **LDPC Decoder** 更正錯誤, 輸出 information bits。

每個模組的細節在後面的章節說明。

### Frame Format

資料以 **frame** 為單位傳送。如 Fig. 1-4 所示, 一個 frame 有 4 個 pilot symbol 和 16 個資料 symbol **(待定)**, 共 80 µs。我們假設通道在一個 frame 內不變, 所以前面 4 個 pilot symbol 算出的 **H**, 可以用在後面 16 個資料 symbol。

<div align="center">

![Fig. 1-4](fig/frame.svg)

**Fig. 1-4** Frame 格式, 每格是一個 4 µs 的 OFDM symbol

</div>

16-PSK 有 16 種相位, 所以一個符號帶 4 bits (2 的 4 次方 = 16)。每個 subcarrier 上, 4 根 TX 天線各送一個符號, 所以一個資料 symbol 最多可以放:

```math
127\ \text{subcarriers} \times 4\ \text{antennas} \times 4\ \text{bits} = 2032\ \text{bits}
```

LDPC 的一個 codeword 是 648 bits, 所以一個資料 symbol 放 **3 個 codeword** (1944 bits), 剩下的 88 bits 補 0。Code rate 是 1/2, 每個 codeword 有 324 個 information bits, 整個 frame 的資料速率是:

```math
R = \frac{16 \times 3 \times 324}{80\ \mu s} = 194.4\ \text{Mbps}
```

### Number Format

硬體用固定的 bit 數存一個實數, 小數點的位置也固定, 這種表示法叫做 **fixed-point**。格式的寫法如下:

- **S3.5**: 有正負號 (signed, two's complement), 3 個整數 bits, 5 個小數 bits, 加上 sign bit 共 **9 bits**。
- **U1.6**: 沒有正負號 (unsigned), 1 個整數 bit, 6 個小數 bits, 共 **7 bits**。

最小的間隔叫做 1 個 **LSB** (Least Significant Bit)。例如 S3.5 的 1 LSB 是 1/32。

模組之間的訊號使用下面的格式。複數的實部和虛部各用一個:

| 訊號 | 格式 | Bits | 1 LSB | 範圍 |
|---|:---:|:---:|:---:|:---:|
| **y** | S3.5 | 9 | 1/32 | -8 ≤ v < 8 |
| **H** | S2.6 | 9 | 1/64 | -4 ≤ v < 4 |
| **R** | S2.6 | 9 | 1/64 | -4 ≤ v < 4 |
| **Q**<sup>H</sup> | S0.8 | 9 | 1/256 | -1 ≤ v < 1 |
| **Q**<sup>H</sup>**y** | S3.6 | 10 | 1/64 | -8 ≤ v < 8 |
| 最佳答案的距離 | U1.6 | 7 | 1/64 | 0 ≤ v < 2 |

這些格式是用 Python 模擬決定的, 測試的方法和結果寫在各章的 Word Length: [`CHE`](02_che.md#word-length)、[`QRD` 和 `QHY`](03_qrd.md#word-length)、[`MIMO_DET`](04_mimo_det.md#word-length)。程式放在 `02_fxp`。

輸出的值超出範圍時要**飽和** (saturate), 也就是輸出範圍內最接近的值, 不能讓高位的 bit 直接消失。

這些範圍的前提是, 每根 TX 天線的資料符號能量是 1, **H** 每個值的平均能量也是 1。我們假設前面的電路已經把訊號調整到這個大小。

**Port 的寫法**: 複數分成 `_re` (實部) 和 `_im` (虛部) 兩個 port, 多個值用 SystemVerilog 的 array。例如 4 根天線的 **y** 是:

```systemverilog
input signed [8:0] in_y_re [0:3],
input signed [8:0] in_y_im [0:3],
```

表格的 Bit width 寫成 9 x 4, 代表 4 個 9-bit 的值。內文和圖中把 `in_y_re` 和 `in_y_im` 合稱 `in_y`, 其他訊號也一樣。

### Allowed Error

RTL 的輸出不用和 Python 每個 bit 都相同, 只要誤差在規定以內, 所以內部的算法和位寬可以自己決定。標準答案叫做 **golden**, 由 Python 的浮點模型 (`01_sw/models`) 算出。

每個模組分開測試, 步驟是:

1. 輸入用前一個模組的 golden 結果, 先捨入成輸入的格式。RTL 和浮點模型用同一份輸入。
2. 浮點模型的輸出只限制在輸出格式的範圍內, 不做捨入。
3. RTL 的輸出減掉 golden, 再除以輸出格式的 1 LSB, 得到每個實數的誤差。實部和虛部分開算。

每個模組規定兩個數值:

- **最大誤差**: 所有輸出中, 誤差絕對值最大的一個。
- **平均誤差**: 所有輸出的誤差絕對值的平均。

只做最後的捨入, 最大誤差就有 0.5 LSB, 平均 0.25 LSB, 其餘是留給模組內部計算的空間。測試資料用 SNR = 16 dB, 至少 30000 個 subcarrier **(待定)**。

### Input

每個 frame 開始時, `in_start` 會和第一個 y(0) 同時拉高一個 cycle。硬體從這裡開始數 symbol: 第 0 到 3 個是 pilot, 第 4 到 19 個是資料。

`in_valid` 為 high 時, 硬體每個 cycle 從 `in_y` 收到一個 y(k), 裡面有 4 根天線的值, `in_k` 是它的 subcarrier 編號。每個 symbol 從 y(0) 依序送到 y(127), 共 128 個。其中 y(127) 會送進來, 但是不使用 (原因見 1.1 的 Pilot)。

天線的訊號會一直進來, 硬體**沒有辦法叫 FFT 停下來等**。如果來不及處理, 資料就會遺失。

### Output

輸出 LDPC 解碼後的 information bits, 介面在[第 6 章](06_ldpc.md)定義。

## 1.3 I/O Specification

| Signal name | Direction | Bit width | Definition |
|---|---|:---:|---|
| `clk` | input | 1 | Clock. |
| `rst_n` | input | 1 | Asynchronous active-low reset. |
| `in_start` **(待定)** | input | 1 | 每個 frame 的第一個 y(0) 為 high. |
| `in_valid` | input | 1 | `in_k` 和 `in_y` 有效時為 high. |
| `in_k` | input | 7 | Subcarrier 編號, 範圍 [0, 127]. |
| `in_y_re [0:3]` | input | 9 x 4 | y(k) 的實部, index 是 RX 天線編號, S3.5. |
| `in_y_im [0:3]` | input | 9 x 4 | y(k) 的虛部, S3.5. |

## 1.4 Specifications

1. Top module name: `MIMO_RX` **(待定)**。
2. Reset 是 **asynchronous**、**active-low**。Reset 後所有輸出都要是 **0**。
3. `in_start` 只在每個 frame 的第一個 y(0) 為 high, 長度 **1 cycle**, 此時 `in_valid` 也是 high。
4. `in_valid` 為 low 時, `in_k` 和 `in_y` 是 **unknown**, 不能使用。
5. 每個 symbol 的 `in_valid` 總共 high **128 cycles**, `in_k` 依序從 0 到 127。
6. 這 128 個 cycle **不一定連續**, 中間可能有空檔, 但一定會在下一個 symbol 開始前送完。
7. `in_k` = **127** 的 `in_y` 不能影響輸出結果。
8. 相鄰兩個 symbol 的 y(0) 間隔 **4 µs**, frame 和 frame 之間也一樣, 沒有額外的空檔。
9. 沒有 `in_ready` 訊號。硬體平均每 **4 µs** 要處理完一個 symbol, 連續輸入多個 frame 時**不能遺失資料**。

## 1.5 Block Diagram

<div align="center">

![Fig. 1-5](fig/block.svg)

**Fig. 1-5** 測試環境

</div>

## 1.6 Sample Waveform

**Input waveform**: 一個 frame 的開頭, 128 個 y 連續輸入。斜線代表 unknown, 灰字的 127 不使用。

<div align="center">

![Fig. 1-6](fig/input_wave.svg)

**Fig. 1-6** 連續輸入

</div>

**Input waveform (有空檔)**: FFT 送得比較慢時, `in_valid` 會斷斷續續, 硬體也要能正確接收 (規則 6)。

<div align="center">

![Fig. 1-7](fig/input_wave_gap.svg)

**Fig. 1-7** 中間有空檔的輸入

</div>

## 1.7 Note

還沒決定的項目:

| 項目 | 目前的建議 | 說明 |
|---|---|---|
| `in_start` | 加 | 沒有它, 硬體不知道現在是 pilot 還是資料 |
| 資料 symbol 數 | 16 | 越多速率越高, 但通道會隨時間改變, 太長 **H** 會過期 |
| 測試資料的數量 | 至少 30000 個 subcarrier | 太少的話, 平均誤差會不穩定 |
| 雜訊的能量 σ² | 加兩個 input: `in_margin` 和 `in_inv_n0` | [第 4 章](04_mimo_det.md#second-distance)和[第 5 章](05_llr.md#llr-calculation)要用, 先假設由外部提供 |
| 輸入端的 clock | 375 MHz | Core clock 1.5 GHz 除以 4, 做時間預算時決定 |
| Top module name | `MIMO_RX` | 寫 RTL 前決定 |

---

[目錄](SPEC.md) | 下一章: [Chapter 2. Channel Estimation](02_che.md)
