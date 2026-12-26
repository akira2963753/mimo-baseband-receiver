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

雜訊 n 是未知的, 沒辦法扣掉, 所以估計值會有 n/X 的誤差。Pilot 的能量越大, 誤差越小。雜訊的大小用 [SNR](01_input.md#noise-and-snr) 表示, 越高代表雜訊越小。

例如 X = 2, h = 0.5, 雜訊剛好是 0.1, 收到的 Y = 1.1, 估計值是 1.1 / 2 = 0.55, 誤差是 0.05。如果 X 改成 4, Y = 2.1, 估計值是 0.525, 誤差減半。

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

### Interpolation and Smoothing

每個 pilot symbol 只在偶數的 subcarrier 放 pilot, 奇數 subcarrier 的通道要靠鄰居推測。這樣做的根據是**相鄰 subcarrier 的通道很接近**, 原因如下。

[第 1 章](01_input.md#ofdm)說過, 一條回音是同一個弦波晚一點到。晚到的時間換算成相位, 和頻率有關: 頻率越高, 同樣的延遲轉的角度越多。延遲一個 sample (12.5 ns) 時, subcarrier 編號每加 1, 相位就多轉 360 / 256 = 1.4 度。

所以就算是最晚的回音 (15 個 sample), 到隔壁的 subcarrier 也只多轉 21 度, 而且它是最弱的一條。所有回音加起來就是 h(k), 每一條都只轉一點點, 總和也就只改變一點點。反過來說, 隔很遠的 subcarrier 轉的角度差很多, 通道就完全不同。回音越長, 通道隨頻率變化越快。

所以奇數 subcarrier 用左右兩個值平均就好, 這個動作叫做**內插** (interpolation)。奇數 subcarrier 省下來的能量可以集中到偶數, 每個 pilot 的能量變成 2 倍, 誤差的能量就減半。

偶數 subcarrier 已經有自己的估計值, 不需要內插, 但是它有雜訊。相鄰 subcarrier 的通道很接近, 雜訊卻互相沒有關係, 所以把相鄰的幾個估計值平均, 通道幾乎不變, 雜訊會互相抵消。這個動作叫做**平滑** (smoothing)。

兩個動作都是取平均, 但是目的不同:

| | 內插 | 平滑 |
|---|---|---|
| 處理哪些 subcarrier | 奇數, 沒有 pilot | 偶數, 有 pilot |
| 目的 | 補上沒有量到的值 | 讓量到的值更準 |
| 可以不做嗎 | 不行, 奇數會沒有通道 | 可以, 但是誤差比較大 |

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

我們的通道模型是 **16-tap Rayleigh**: 一共有 16 條回音, 每條差 12.5 ns, 越晚到的越弱。它是 frequency-selective, 而且在一個 frame 內不變, 所以符合條件。下表列出實際的數字:

| 方向 | 要求 | 我們的情況 |
|---|---|---|
| 時間 | 一個 frame (80 µs) 內幾乎不變 | 走路的速度 (5 km/h) 下, 通道約 18 ms 才會明顯改變, 是 frame 的 200 倍以上 |
| 頻率 | 相鄰兩個 pilot 的通道要接近, 才能內插 | 相鄰兩個 pilot 的相關性是 98% |
| CP | 要比最長的回音長 | 最長的回音 188 ns, CP 是 800 ns |

時間那一列是用 5.2 GHz 的載波估算。模擬中的通道在 frame 內完全不變, 沒有包含這個影響。

> **Note**: 我們只放偶數 subcarrier, 又做了平滑, 所以回音不能太長。目前回音的分散程度 (RMS delay spread) 約 49 ns, 平滑造成的誤差是 -27 dB。如果增加到 75 ns, 誤差會變成 -20 dB, 在 SNR = 16 dB 時不平滑反而比較好。

## 2.2 Design Description

### Pilot Pattern

在第 t 個 pilot symbol, TX 天線 t 送出的值是:

```math
X(k) = \begin{cases} \sqrt{0.8}\,(1 - 3j), & k \bmod 4 = 0 \\ \sqrt{0.8}\,(3 - j), & k \bmod 4 = 2 \\ 0, & k \text{ is odd} \end{cases}
```

每個 pilot 的能量是 8。資料 symbol 的每個 subcarrier 有 4 根天線, 每根的能量是 1, 總共是 4。Pilot 只用一半的 subcarrier, 每個給 8, 平均也是 4, 所以兩種 symbol 的發射功率相同。

### Algorithm

每個 pilot symbol 分成 3 個步驟計算, 如 Fig. 2-3 所示。4 根 RX 天線的算法完全一樣, 各自獨立, 以下只寫其中一根。

<div align="center">

![Fig. 2-3](fig/che_steps.svg)

**Fig. 2-3** CHE 的 3 個步驟, 粗框是 s(4) 和 h(5) 的例子

</div>

**(1) Divide**

在偶數 subcarrier, 把收到的值除以 pilot:

```math
g(k) = \frac{Y(k)}{X(k)} = \frac{Y(k)\,X^{\ast}(k)}{8}, \qquad k = 0, 2, \dots, 254
```

這裡不需要除法器, 也不需要複數乘法器。Pilot 的實部和虛部只有 1 和 3 兩種大小, 所以乘法可以用移位和加法完成 (3a = 2a + a)。例如 k mod 4 = 0 時:

```math
Y\,(1 + 3j) = (Y_r - 3Y_i) + j\,(3Y_r + Y_i)
```

最後再乘上固定的常數 0.1118 (= √0.8 / 8)。

**(2) Smooth**

用左右相鄰的 pilot 做加權平均, 權重是 1、2、1:

```math
s(k) = \frac{g(k-2) + 2g(k) + g(k+2)}{4}, \qquad k = 2, 4, \dots, 252
```

最左和最右的 pilot 少了一個鄰居, 所以不做平滑: s(0) = g(0), s(254) = g(254)。

**(3) Interpolate**

偶數 subcarrier 直接輸出, 奇數 subcarrier 取左右平均:

```math
h(k) = s(k) \quad (k\ \text{even}), \qquad h(k) = \frac{s(k-1) + s(k+1)}{2} \quad (k\ \text{odd})
```

**A Small Example**

用一根 RX 天線的 k = 4 走一次步驟 1。假設真正的通道是 h = 0.5 + 0.5j, 沒有雜訊:

1. k mod 4 = 0, 所以 TX 送出 √0.8 (1 - 3j)。RX 收到 Y = h X = 1.789 - 0.894j。
2. 乘上 (1 + 3j)。實部是 1.789 - 3 x (-0.894) = 4.472, 虛部是 3 x 1.789 + (-0.894) = 4.472。
3. 乘上 0.1118, 得到 g(4) = 0.5 + 0.5j, 就是原本的 h。

**為什麼平滑有效**, 可以直接算出來。多個互相沒有關係的雜訊加權平均之後, 能量要乘上「權重平方的總和」。把每個 g 的雜訊能量當成 1:

| | 權重 | 雜訊的能量 |
|---|---|:---:|
| 不平滑, 偶數 k | 1 | 1 |
| 不平滑, 奇數 k | 1/2, 1/2 | 1/4 + 1/4 = 0.5 |
| 平滑, 偶數 k | 1/4, 2/4, 1/4 | 1/16 + 4/16 + 1/16 = 0.375 |
| 平滑, 奇數 k | 1/8, 3/8, 3/8, 1/8 | (1 + 9 + 9 + 1) / 64 = 0.3125 |

最後一列的權重, 是把兩個相鄰的 s 代入步驟 3 展開得到的。偶數和奇數各佔一半, 所以平均的雜訊能量從 0.75 降到 0.34, 不到一半, 也就是少 3.4 dB。

用 1、2、1 而不是 1、1、1, 是因為自己的值最準, 權重應該最大, 而且除以 4 只要移動小數點。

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

數字越低越準。-20 dB 代表誤差的能量是 **H** 的 1% (dB 的意思見 [Noise and SNR](01_input.md#noise-and-snr))。結果如 Fig. 2-5 所示。

<div align="center">

![Fig. 2-5](fig/che_error.svg)

**Fig. 2-5** CHE 的誤差, 紅線只做步驟 1 和 3, 藍線做步驟 1、2、3

</div>

- **紅線**: 誤差幾乎都來自雜訊, 所以 SNR 每增加 1 dB, 誤差就減少約 1 dB。
- **藍線 (採用)**: 平滑抵消了一部分的雜訊, 在 SNR = 16 dB 時, 誤差從 -20.2 dB 降到 **-22.0 dB**。

這兩個數字和上面的計算吻合。Pilot 的能量是 8, 所以 g 的雜訊能量是 σ² / 8 = 0.1005 / 8, 也就是 -19.0 dB。不平滑時乘上 0.75, 是 -20.3 dB。平滑時乘上 0.34, 是 -23.6 dB, 再加上下面說的 -27.1 dB, 合起來是 -22.0 dB。

平滑的缺點是會把通道本身也稍微抹平。就算完全沒有雜訊, 誤差還是有 -27.1 dB, 也就是圖中的虛線。所以 SNR 很高時藍線會變平, **超過約 20 dB 之後, 不平滑反而比較準**。我們的系統在 16 dB 附近工作, 所以採用平滑, 硬體只多了幾個加法器。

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

Fig. 2-7 是硬體架構。黑線是資料, 藍線是控制訊號, 灰色數字是 bit 數。

4 根 RX 天線**共用一條 lane**, 每個 cycle 處理一根。可以共用是因為時間夠: 輸入至少隔 5 cycles, 而且只有偶數 k 有 pilot, 所以每 **10 cycles** 才有一筆 pilot。一筆 pilot 要算出兩個 subcarrier (一個奇數、一個偶數), 每個有 4 根天線, 共 2 x 4 = **8 cycles**。

<div align="center">

![Fig. 2-7](fig/che_block.svg)

**Fig. 2-7** CHE 的硬體架構

</div>

- **Input Register**: 一次收下 4 根天線的 **y**, 之後每個 cycle 送出一根。
- **Remove Pilot 的 DFF**: 4 根天線輪流通過, 所以同一根天線的前一個 pilot 在 4 個 cycle 之前, 中間要放 4 個 DFF。圖上的 4 DFF 就是接成一排的 4 個 register。
- **Smooth 的 DFF**: 前 4 個 cycles 算奇數 k, 用 S(k-2) 和 S(k) 的平均。後 4 個 cycles 算偶數 k, 只需要 S(k), 所以把剛才的 4 個 S(k) 繞回去再用一次。
- **Output**: 先算完的 3 根天線在 DFF 等第 4 根, 到齊後 4 個值一起輸出。

以收到 pilot y(8) 為例, 接下來的 8 cycles 會算出 **H**(5) 和 **H**(6)。因為平滑 s(6) 要用到 g(8), 所以收到 k 的時候, 算的是 k - 3 和 k - 2:

| Cycle | 天線 | 做什麼 |
|:---:|:---:|---|
| 0 到 3 | 0、1、2、3 | 算 g(8), 再算 s(6) = (g(4) + 2g(6) + g(8)) / 4, 輸出 h(5) = (s(4) + s(6)) / 2 |
| 4 到 7 | 0、1、2、3 | 拿剛才存的 s(6), 輸出 h(6) = s(6) |

這樣加減法電路只要 1 份, 不用 4 份, 存資料的 register 也從 728 bits 減少到 554 bits。

平滑的除以 4 和內插的除以 2 只要移動小數點, 不需要電路, 所以這兩級只做加法。不用平滑的邊緣要乘 4, 不用內插的偶數 subcarrier 要乘 2, 這樣小數點的位置才會一致。

常數 0.1118 留到最後才乘, 用 229 / 2048 近似。因為 229 = 256 - 32 + 4 + 1, 只要移位和加減, 不需要乘法器。加上 4096 是為了四捨五入, 再右移 13 bits 就得到 S2.6 的輸出。

一個 pilot symbol 只能得到 **H** 的一個 column, 所以要先存進 **H memory**, 等 4 個 column 都到齊。H memory 在 `CHE` 的外面, 位置見 [Fig. 1-4](01_input.md#system-flow)。H memory 的一格存一個 column, `QRD` 每 2 cycles 讀一格, 也就是 400 MHz 的 1 cycle。前 3 個 column 都已經存好, 所以第 4 個 column 的 **H**(k) 一寫進去, `QRD` 就可以開始算這個 k, 不用等整個 symbol 結束。

H memory 用 **single-port** SRAM, 一個 cycle 只能讀一格或寫一格。`QRD` 每 8 cycles 讀 4 格, `CHE` 至少隔 4 cycles 才寫一格, 所以輪流用就夠了。兩邊同時要用時讓 `QRD` 先讀, `CHE` 的結果先放在一個 register, 最多等 4 cycles。還有結果在等的時候, `QRD` 晚 1 cycle 再開始讀下一個矩陣。

一個 column 有 4 個複數, 每個 18 bits, 共 72 bits, 所以總容量是:

```math
4\ \text{columns} \times 255\ \text{subcarriers} \times 72\ \text{bits} = 73440\ \text{bits}
```

### Input

輸入訊號和[第 1 章](01_input.md)相同, 多了一個 `in_tx`, 表示現在是第幾個 pilot symbol, 也就是哪一根 TX 天線在送。它由 [Fig. 1-4](01_input.md#system-flow) 的 symbol counter 產生。資料 symbol 不會進到 `CHE`。

### Output

每個 pilot symbol 輸出 255 筆, `out_k` 從 0 依序到 254, 相鄰兩筆至少隔 4 cycles。`out_h` 是 **H**(k) 第 `out_tx` 個 column 的 4 個值。

平滑和內插都要用到右邊的 pilot, 例如 h(5) 要等 g(8) 到了才能算, 所以輸出會比輸入晚。最後的 h(253) 和 h(254) 後面沒有新的 pilot, 由 `Control` 在 k = 254 的 8 cycles 後讓資料多走一輪, 才會輸出。

## 2.3 I/O Specification

| Signal name | Direction | Bit width | Definition |
|---|---|:---:|---|
| `clk` | input | 1 | 400 MHz clock. |
| `rst_n` | input | 1 | Asynchronous active-low reset. |
| `in_valid` | input | 1 | Pilot symbol 的 `in_tx`、`in_k`、`in_y` 有效時為 high. |
| `in_tx` | input | 2 | 第幾個 pilot symbol, 範圍 [0, 3]. |
| `in_k` | input | 8 | Subcarrier 編號, 範圍 [0, 255]. |
| `in_y_re [0:3]` | input | 9 x 4 | y(k) 的實部, 和[第 1 章](01_input.md)相同, S3.5. |
| `in_y_im [0:3]` | input | 9 x 4 | y(k) 的虛部, S3.5. |
| `out_valid` | output | 1 | `out_tx`、`out_k`、`out_h` 有效時為 high. |
| `out_tx` | output | 2 | **H** 的第幾個 column, 範圍 [0, 3]. |
| `out_k` | output | 8 | Subcarrier 編號, 範圍 [0, 254]. |
| `out_h_re [0:3]` | output | 9 x 4 | **H**(k) 第 `out_tx` 個 column 的實部, index 是 RX 天線編號, S2.6. |
| `out_h_im [0:3]` | output | 9 x 4 | 同上, 虛部. |

## 2.4 Specifications

1. Module name: `CHE`。
2. Reset 是 **asynchronous**、**active-low**。Reset 後所有輸出都要是 **0**。
3. `in_valid` 只在 pilot symbol 為 high。每個 frame 的 `in_tx` 依序是 **0、1、2、3**, 在同一個 symbol 內不變。
4. 輸入的順序和時間照[第 1 章](01_input.md)的規則: 相鄰兩筆 `in_valid` 至少隔 **5 cycles**, 而且不能叫前面停下來等。
5. `in_k` 是**奇數**時 (包含 255), `in_y` 不能影響輸出結果。
6. 每個 pilot symbol 的 `out_valid` 總共 high **255 cycles**, `out_k` 依序從 0 到 254。相鄰兩筆 `out_valid` 至少隔 **4 cycles**。
7. `out_valid` 為 low 時, `out_tx`、`out_k`、`out_h` 都要是 **0**。
8. 從收到 `in_k` = 254 到輸出 `out_k` = 254, 最多 **24 cycles**。
9. `out_h` 的最大誤差是 **1 LSB**, 平均誤差是 **0.5 LSB** (1 LSB = 1/64, 算法見 [1.2 的 Allowed Error](01_input.md#allowed-error))。

就算誤差全部用到上限, **H** 的誤差 (2.2 的 Performance) 也只增加 0.18 dB。

## 2.5 Sample Waveform

以 P1 (`in_tx` = 1) 為例, `CHE` 的輸入和輸出如 Fig. 2-8 所示。輸入每 5 cycles 一筆, 斜線代表 unknown。

<div align="center">

![Fig. 2-8](fig/che_wave.svg)

**Fig. 2-8** CHE 的輸入和輸出

</div>

---

[目錄](SPEC.md) | 上一章: [Chapter 1. Input Interface](01_input.md) | 下一章: [Chapter 3. QR Decomposition](03_qrd.md)
