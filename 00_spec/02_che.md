[目錄](SPEC.md) | 上一章: [Chapter 1. Input Interface](01_input.md) | 下一章: [Chapter 3. QR Decomposition](03_qrd.md)

# Chapter 2. Channel Estimation

這章說明怎麼用 4 個 pilot symbol 算出每個 subcarrier 的 **H**。負責的模組是 `CHE`, 算好的 **H** 交給[下一章](03_qrd.md)的 `QRD`。

## 2.1 Preliminary

### Channel Estimation

先看最簡單的情況, 只有 1 根 TX 天線和 1 根 RX 天線。收到的值是:

```math
Y = hX + n
```

如果 X 是 pilot, RX 事先知道它的值, 就可以把 Y 除以 X, 得到通道的估計值:

```math
\hat{h} = \frac{Y}{X} = h + \frac{n}{X}
```

雜訊 n 是未知的, 沒辦法扣掉, 所以估計值會有 n/X 的誤差。Pilot 的能量越大, 誤差越小。訊號和雜訊的能量比叫做 **SNR** (Signal-to-Noise Ratio), 用 dB 表示, 越高代表雜訊越小。

我們的系統有 4 根 TX 天線。如果 4 根同時送 pilot, 一根 RX 天線只會收到一個值, 裡面卻混了 4 個未知的 h, 這樣解不出來。所以 TX 天線要**輪流送**, 如 Fig. 2-1 所示, 第 t 個 pilot symbol 只有 TX 天線 t 在送, 其他 3 根都送 0。

<div align="center">

![Fig. 2-1](fig/pilot_turn.svg)

**Fig. 2-1** Pilot 的傳送順序, 每個 pilot symbol 得到 H 的一個 column

</div>

以 P0 為例, 只有 TX0 送出 pilot X, 其他 3 根都送 0。代入[第 1 章](01_input.md#mimo)的 4x4 矩陣式子:

```math
\begin{bmatrix} Y_0 \\ Y_1 \\ Y_2 \\ Y_3 \end{bmatrix}
=
\begin{bmatrix}
h_{00} & h_{01} & h_{02} & h_{03} \\
h_{10} & h_{11} & h_{12} & h_{13} \\
h_{20} & h_{21} & h_{22} & h_{23} \\
h_{30} & h_{31} & h_{32} & h_{33}
\end{bmatrix}
\begin{bmatrix} X \\ 0 \\ 0 \\ 0 \end{bmatrix}
+
\begin{bmatrix} n_0 \\ n_1 \\ n_2 \\ n_3 \end{bmatrix}
=
\begin{bmatrix}
h_{00}X + n_0 \\
h_{10}X + n_1 \\
h_{20}X + n_2 \\
h_{30}X + n_3
\end{bmatrix}
```

乘開之後, 第 1 到 3 個 column 都被 0 消掉了, 4 根 RX 天線收到的值分別只和 h00、h10、h20、h30 有關, 剛好是 **H** 的第 0 個 column。把 Y0 到 Y3 各自除以 X, 就能算出這 4 個值。同理, P1、P2、P3 分別得到第 1、2、3 個 column, 所以 4 個 pilot symbol 就能湊齊整個 **H**, pilot symbol 的數量等於 TX 天線的數量。

每個 pilot symbol 只在偶數的 subcarrier 放 pilot。回音的延遲很短時, 相鄰 subcarrier 的通道會很接近, 所以奇數 subcarrier 用左右兩個值平均就好, 這個動作叫做**內插** (interpolation)。奇數 subcarrier 省下來的能量可以集中到偶數, 每個 pilot 的能量變成 2 倍, 誤差的能量就減半。

算出來的估計值還可以再處理一次, 讓雜訊更小。相鄰 subcarrier 的通道很接近, 雜訊卻互相沒有關係, 所以把相鄰的幾個估計值平均, 通道幾乎不變, 雜訊會互相抵消。這個動作叫做**平滑** (smoothing)。

### Pilot Arrangement

Pilot 要放在哪些 symbol 和哪些 subcarrier, 常見的排法有 3 種, 如 Fig. 2-2 所示:

| 類型 | Pilot 放在哪裡 | 通道隨頻率變化 | 通道隨時間變化 |
|---|---|---|---|
| **Block-type** | 隔一段時間, 用整個 OFDM symbol 送 pilot | 可以很大 | 要慢 |
| **Comb-type** | 每個 symbol 都有, 但只佔固定的幾個 subcarrier | 不能太大 | 可以快 |
| **Grid-type** | 時間和頻率都隔一段才放一個 | 不能太大 | 不能太快 |

<div align="center">

![Fig. 2-2](fig/pilot_types.svg)

**Fig. 2-2** 3 種 pilot 排列方式和我們的設計

</div>

我們用的是 **block-type**: pilot 集中在 frame 最前面的 4 個 symbol, 後面的資料 symbol 裡沒有 pilot。和標準的 block-type 相比, 我們只放在偶數 subcarrier, 所以頻率方向要內插, 這一點和 comb-type 相同。

選 block-type 是因為我們假設通道在一個 frame 內不變, 所以 **H** 和後面的 QRD 每個 frame 只要算一次。如果用 comb-type, 每個 symbol 都會更新 **H**, QRD 也要跟著重算, 運算量會大很多。

代價是, 如果通道變化太快, frame 後段的 **H** 就會過期。這也是資料 symbol 的數量不能太多的原因。

Block-type 直接量每個 subcarrier, 所以適合每個 subcarrier 通道都不一樣的環境, 條件是通道隨時間的變化要慢。這種通道叫做 **frequency-selective**, 是由回音造成的。

我們的通道模型是 **8-tap Rayleigh**: 一共有 8 條回音, 每條差 25 ns, 越晚到的越弱。它是 frequency-selective, 而且在一個 frame 內不變, 所以符合條件。下表列出實際的數字:

| 方向 | 要求 | 我們的情況 |
|---|---|---|
| 時間 | 一個 frame (80 µs) 內幾乎不變 | 走路的速度 (5 km/h) 下, 通道約 18 ms 才會明顯改變, 是 frame 的 200 倍以上 |
| 頻率 | 相鄰兩個 pilot 的通道要接近, 才能內插 | 相鄰兩個 pilot 的相關性是 98% |
| CP | 要比最長的回音長 | 最長的回音 175 ns, CP 是 800 ns |

時間那一列是用 5.2 GHz 的載波估算。模擬中的通道在 frame 內完全不變, 沒有包含這個影響。

> **Note**: 我們只放偶數 subcarrier, 又做了平滑, 所以回音不能太長。目前回音的分散程度 (RMS delay spread) 約 49 ns, 平滑造成的誤差是 -28 dB。如果增加到 75 ns, 誤差會變成 -20 dB, 在 SNR = 16 dB 時不平滑反而比較好。

## 2.2 Design Description

### Pilot Pattern

在第 t 個 pilot symbol, TX 天線 t 送出的值是:

```math
X(k) = \begin{cases} \sqrt{0.8}\,(1 - 3j), & k \bmod 4 = 0 \\ \sqrt{0.8}\,(3 - j), & k \bmod 4 = 2 \\ 0, & k \text{ is odd} \end{cases}
```

每個 pilot 的能量是 8 **(待定)**。資料 symbol 的每個 subcarrier 有 4 根天線, 每根的能量是 1, 總共是 4。Pilot 只用一半的 subcarrier, 每個給 8, 平均也是 4, 所以兩種 symbol 的發射功率相同。

### Algorithm

每個 pilot symbol 分成 3 個步驟計算, 如 Fig. 2-3 所示。4 根 RX 天線的算法完全一樣, 各自獨立, 以下只寫其中一根。

<div align="center">

![Fig. 2-3](fig/che_steps.svg)

**Fig. 2-3** CHE 的 3 個步驟, 粗框是 s(4) 和 h(5) 的例子

</div>

**(1) Divide**

在偶數 subcarrier, 把收到的值除以 pilot:

```math
g(k) = \frac{Y(k)}{X(k)} = \frac{Y(k)\,X^{\ast}(k)}{8}, \qquad k = 0, 2, \dots, 126
```

這裡不需要除法器, 也不需要複數乘法器。Pilot 的實部和虛部只有 1 和 3 兩種大小, 所以乘法可以用移位和加法完成 (3a = 2a + a)。例如 k mod 4 = 0 時:

```math
Y\,(1 + 3j) = (Y_r - 3Y_i) + j\,(3Y_r + Y_i)
```

最後再乘上固定的常數 0.1118 (= √0.8 / 8)。

**(2) Smooth**

用左右相鄰的 pilot 做加權平均, 權重是 1、2、1:

```math
s(k) = \frac{g(k-2) + 2g(k) + g(k+2)}{4}, \qquad k = 2, 4, \dots, 124
```

最左和最右的 pilot 少了一個鄰居, 所以不做平滑: s(0) = g(0), s(126) = g(126)。

**(3) Interpolate**

偶數 subcarrier 直接輸出, 奇數 subcarrier 取左右平均:

```math
h(k) = s(k) \quad (k\ \text{even}), \qquad h(k) = \frac{s(k-1) + s(k+1)}{2} \quad (k\ \text{odd})
```

Fig. 2-4 是一個模擬的例子。橘點是步驟 1 的結果, 因為雜訊而上下跳動。經過平滑和內插後, 藍線比較接近真正的通道。

<div align="center">

![Fig. 2-4](fig/che_example.svg)

**Fig. 2-4** 通道估計的例子, SNR = 16 dB, 只畫 h00 的實部

</div>

### Performance

`CHE` 的好壞用 **H 的誤差**來看, 也就是估計值和真正的 **H** 差多少, 只和 `CHE` 有關, 不受後面模組的影響:

```math
\text{error} = 10\log_{10} \frac{\text{average of } |\hat{h} - h|^2}{\text{average of } |h|^2}\ \text{dB}
```

數字越低越準。-20 dB 代表誤差的能量是 **H** 的 1%。結果如 Fig. 2-5 所示。

<div align="center">

![Fig. 2-5](fig/che_error.svg)

**Fig. 2-5** CHE 的誤差, 紅線只做步驟 1 和 3, 藍線做步驟 1、2、3

</div>

- **紅線**: 誤差幾乎都來自雜訊, 所以 SNR 每增加 1 dB, 誤差就減少約 1 dB。
- **藍線 (採用)**: 平滑抵消了一部分的雜訊, 在 SNR = 16 dB 時, 誤差從 -20.2 dB 降到 **-22.2 dB**。

平滑的缺點是會把通道本身也稍微抹平。就算完全沒有雜訊, 誤差還是有 -27.9 dB, 也就是圖中的虛線。所以 SNR 很高時藍線會變平, **超過約 21 dB 之後, 不平滑反而比較準**。我們的系統在 16 dB 附近工作, 所以採用平滑, 硬體只多了幾個加法器。

### Word Length

輸入 **y** 和輸出 **H** 要用幾個 bits, 是用模擬決定的。整數 bits 要裝得下訊號的範圍, 所以固定不變, **y** 是 3 個, **H** 是 2 個, 只改變小數 bits。

作法是從浮點模型開始, 一次只捨入其中一個訊號, 看 Performance 的 **H** 誤差增加多少。SNR 是 16 dB, 上限訂為 0.2 dB, 估計會讓整個系統多需要約 0.04 dB 的 SNR。結果如 Fig. 2-6 所示, 綠色在上限以內, 紅色超過上限, 虛線是選定的格式。

<div align="center">

![Fig. 2-6](fig/che_width.svg)

**Fig. 2-6** CHE 的位寬和 H 的誤差

</div>

| 訊號 | 選定的格式 | Bits | **H** 的誤差增加 |
|---|:---:|:---:|:---:|
| 輸入 **y** | S3.5 | 9 | 0.013 dB |
| 輸出 **H** | S2.6 | 9 | 0.028 dB |
| 兩個一起 | | | **0.042 dB** |

選定的位置都在曲線剛變平的地方, 再多 1 個 bit 只改善 0.02 dB 左右或更少。兩個一起只增加 0.042 dB, 剩下的空間留給 RTL 內部計算的誤差, 也就是 2.4 的規則 9。

只看 `CHE` 的話, **y** 用 S3.4 就夠了。但是資料 symbol 也用同一個輸入, 在 [`QRD` 的分析](03_qrd.md#word-length)中, S3.4 的損失是 S3.5 的 4 倍以上, 所以選 S3.5。

### Hardware Architecture

Fig. 2-7 是硬體架構。`CHE` 裡有 4 條相同的 lane, 各處理一根 RX 天線, 每個 cycle 輸出一個 subcarrier。

<div align="center">

![Fig. 2-7](fig/che_block.svg)

**Fig. 2-7** CHE 和 H memory

</div>

一個 pilot symbol 只能得到 **H** 的一個 column, 所以要先存進 **H memory**, 等 4 個 column 都到齊。H memory 分成 4 個 bank, 每個 bank 存一個 column。讀的時候 4 個 bank 用同一個位址 k, 一次就能讀出整個 **H**(k)。一個 column 有 4 個複數, 每個 18 bits, 共 72 bits, 所以總容量是:

```math
4\ \text{banks} \times 127\ \text{subcarriers} \times 72\ \text{bits} = 36576\ \text{bits}
```

### Input

輸入訊號和[第 1 章](01_input.md)相同, 多了一個 `in_tx`, 表示現在是第幾個 pilot symbol, 也就是哪一根 TX 天線在送。它由 [Fig. 1-3](01_input.md#system-flow) 的 symbol counter 產生。資料 symbol 不會進到 `CHE`。

### Output

每個 pilot symbol 輸出 127 個 cycle, `out_k` 從 0 依序到 126。`out_h` 是 **H**(k) 第 `out_tx` 個 column 的 4 個值。

平滑和內插都要用到右邊的 pilot, 例如 h(5) 要等 g(8) 到了才能算, 所以輸出會比輸入晚幾個 cycle。

## 2.3 I/O Specification

| Signal name | Direction | Bit width | Definition |
|---|---|:---:|---|
| `clk` | input | 1 | Clock. |
| `rst_n` | input | 1 | Asynchronous active-low reset. |
| `in_valid` | input | 1 | Pilot symbol 的 `in_tx`、`in_k`、`in_y` 有效時為 high. |
| `in_tx` | input | 2 | 第幾個 pilot symbol, 範圍 [0, 3]. |
| `in_k` | input | 7 | Subcarrier 編號, 範圍 [0, 127]. |
| `in_y_re [0:3]` | input | 9 x 4 | y(k) 的實部, 和[第 1 章](01_input.md)相同, S3.5. |
| `in_y_im [0:3]` | input | 9 x 4 | y(k) 的虛部, S3.5. |
| `out_valid` | output | 1 | `out_tx`、`out_k`、`out_h` 有效時為 high. |
| `out_tx` | output | 2 | **H** 的第幾個 column, 範圍 [0, 3]. |
| `out_k` | output | 7 | Subcarrier 編號, 範圍 [0, 126]. |
| `out_h_re [0:3]` | output | 9 x 4 | **H**(k) 第 `out_tx` 個 column 的實部, index 是 RX 天線編號, S2.6. |
| `out_h_im [0:3]` | output | 9 x 4 | 同上, 虛部. |

## 2.4 Specifications

1. Module name: `CHE`。
2. Reset 是 **asynchronous**、**active-low**。Reset 後所有輸出都要是 **0**。
3. `in_valid` 只在 pilot symbol 為 high。每個 frame 的 `in_tx` 依序是 **0、1、2、3**, 在同一個 symbol 內不變。
4. 輸入的順序和時間照[第 1 章](01_input.md)的規則: 中間可能有空檔, 而且不能叫前面停下來等。
5. `in_k` 是**奇數**時 (包含 127), `in_y` 不能影響輸出結果。
6. 每個 pilot symbol 的 `out_valid` 總共 high **127 cycles**, `out_k` 依序從 0 到 126。
7. `out_valid` 為 low 時, `out_tx`、`out_k`、`out_h` 都要是 **0**。
8. 從收到 `in_k` = 126 到輸出 `out_k` = 126, 最多 **16 cycles** **(待定)**。
9. `out_h` 的最大誤差是 **1 LSB**, 平均誤差是 **0.5 LSB** (1 LSB = 1/64, 算法見 [1.2 的 Allowed Error](01_input.md#allowed-error))。

就算誤差全部用到上限, **H** 的誤差 (2.2 的 Performance) 也只增加 0.18 dB。

## 2.5 Sample Waveform

以 P1 (`in_tx` = 1) 為例, `CHE` 的輸入和輸出如 Fig. 2-8 所示。輸入是連續的, 斜線代表 unknown。

<div align="center">

![Fig. 2-8](fig/che_wave.svg)

**Fig. 2-8** CHE 的輸入和輸出

</div>

## 2.6 Note

還沒決定的項目:

| 項目 | 目前的建議 | 說明 |
|---|---|---|
| Pilot 能量 | 8 | 讓 pilot 和資料 symbol 的發射功率相同 |
| 延遲上限 | 16 cycles | 寫 RTL 前決定 |

現有的 CHE (HW5) 可以拿來改, 需要調整的地方:

| 項目 | 現有的 CHE | 這個系統需要的 |
|---|---|---|
| RX 天線 | 1 根 | 4 根同時處理 |
| 位寬 | 輸入和輸出都是 16 bits | 輸入和輸出都是 9 bits |
| Divide 的常數 | 0.1 (pilot 能量 10) | 0.1118 (pilot 能量 8) |
| 平滑 | 沒有 | 要加上 |
| 內插 | 有 | 可以沿用 |
| `in_tx`, `out_tx` | 沒有 | 要加上 |

---

[目錄](SPEC.md) | 上一章: [Chapter 1. Input Interface](01_input.md) | 下一章: [Chapter 3. QR Decomposition](03_qrd.md)
