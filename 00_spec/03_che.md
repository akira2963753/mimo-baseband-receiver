[目錄](SPEC.md) | 上一章: [Chapter 2. System Architecture](02_architecture.md) | 下一章: [Chapter 4. QR Decomposition](04_qrd.md)

# Chapter 3. Channel Estimation

本章說明以 4 個 pilot symbol 估計每個 subcarrier 的通道矩陣 **H**(k) 的方法, 以及對應的硬體 `CHE`。

- **輸入**: pilot symbol 的 **y**(k)。
- **輸出**: **H**(k), 每個 pilot symbol 產生一個 column, 由[第 4 章](04_qrd.md)的 `QRD` 使用。
- **所需的觀念**: [Pilot](01_system_model.md#16-pilot)、[SNR](01_system_model.md#14-noise-and-snr) 和 [Frame Format](01_system_model.md#18-frame-format)。

## 3.1 Preliminary

### Channel Estimation

[1.6](01_system_model.md#16-pilot) 以沒有雜訊的情況說明 pilot 的用途。加入雜訊之後, 1 根 TX 天線和 1 根 RX 天線的接收值是:

```math
Y = hX + n
```

X 是 pilot, RX 已知其值, 因此將 Y 除以 X 得到通道的估計值:

```math
\hat{h} = \frac{Y}{X} = h + \frac{n}{X}
```

雜訊 n 未知, 無法扣除, 因此估計值包含 n/X 的誤差。Pilot 的能量越大, 誤差越小。例如 X = 2、h = 0.5、n = 0.1 時, Y = 1.1, 估計值是 1.1 / 2 = 0.55, 誤差是 0.05。X 改為 4 時, Y = 2.1, 估計值是 0.525, 誤差減半。

本系統有 4 根 TX 天線。4 根天線同時傳送 pilot 時, 一根 RX 天線的一個接收值包含 4 個未知的 h, 無法求解。因此 TX 天線**輪流傳送** pilot, 如 Fig. 3-1 所示: 第 t 個 pilot symbol 只有 TX 天線 t 傳送, 其他 3 根傳送 0。

<div align="center">

![Fig. 3-1](fig/pilot_turn.svg)

**Fig. 3-1** Pilot 的傳送順序, 每個 pilot symbol 得到 H 的一個 column

</div>

以 P0 為例, 只有 TX 天線 0 傳送 pilot X。代入 [1.3](01_system_model.md#13-mimo) 的矩陣式:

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

**H** 的第 1 到 3 個 column 乘以 0, 因此 4 根 RX 天線的接收值分別只與 h00、h10、h20、h30 有關, 即 **H** 的第 0 個 column。將 Y0 到 Y3 各自除以 X, 即得到這 4 個值的估計。同理, P1、P2、P3 分別得到第 1、2、3 個 column。因此估計完整的 **H** 需要 4 個 pilot symbol, 數目等於 TX 天線的數目。

### Pilot Arrangement

Pilot 在時間和頻率上的排列方式決定通道估計的更新頻率, 以及是否需要由相鄰的值推算。常見的排列方式有 3 種, 如 Fig. 3-2 所示:

| 類型 | Pilot 的位置 | 可容許的頻率變化 | 可容許的時間變化 |
|---|---|---|---|
| **Block-type** | 每隔一段時間, 以整個 OFDM symbol 傳送 pilot | 大 | 慢 |
| **Comb-type** | 每個 symbol 都有 pilot, 但是只佔固定的 subcarrier | 小 | 快 |
| **Grid-type** | 時間和頻率上都間隔放置 | 小 | 中等 |

<div align="center">

![Fig. 3-2](fig/pilot_types.svg)

**Fig. 3-2** 3 種 pilot 排列方式和本系統的設計

</div>

本系統採用 **block-type**: pilot 集中在 frame 開頭的 4 個 symbol, 資料 symbol 中沒有 pilot。選擇的依據是通道在一個 frame 內不變的假設, 因此 **H** 和後續的 QR decomposition 每個 frame 只需要計算一次。若採用 comb-type, 每個 symbol 都更新 **H**, QR decomposition 也必須重新計算, 運算量大幅增加。Block-type 的限制是通道變化過快時, frame 後段的 **H** 與實際通道不符。

與標準的 block-type 不同, 本系統的 pilot 只放置在**偶數**的 subcarrier。奇數 subcarrier 的能量集中到偶數, 使每個 pilot 的能量成為 2 倍, 估計誤差的能量減半。奇數 subcarrier 的通道則由相鄰的估計值推算, 因此相鄰 subcarrier 的通道必須相近。

本系統的通道模型是 **16-tap Rayleigh**: 共有 16 條路徑, 相鄰路徑的延遲相差 12.5 ns, 延遲越長的路徑平均能量越低。這種通道隨頻率變化, 稱為 **frequency-selective**。上述假設的檢查如下:

| 方向 | 要求 | 本系統 |
|---|---|---|
| 時間 | 一個 frame (80 µs) 內幾乎不變 | 移動速度 5 km/h 時, 通道約 18 ms 才有明顯的改變, 是 frame 的 200 倍以上 |
| 頻率 | 相鄰兩個 pilot 的通道相近 | 相鄰兩個 pilot 的相關性是 98% |
| CP | 不短於最長的回音 | 最長的回音是 188 ns, CP 是 800 ns |

時間方向的估算假設載波頻率是 5.2 GHz。模擬中的通道在 frame 內完全不變, 不包含時間變化的影響。

### Interpolation

相鄰 subcarrier 的通道相近, 原因可由 [1.5](01_system_model.md#15-ofdm) 的 h(k) 式子說明。第 l 條路徑的相位是 -2πkl / 256, 因此 k 增加 1 時, 延遲 1 個 sample 的路徑旋轉 360 / 256 = 1.4 度。延遲最長的路徑 (15 個 sample) 旋轉 21 度, 但是其平均能量最低。每條路徑的旋轉角度都很小, 因此總和 h(k) 的變化也很小。反之, k 相差很大時, 各路徑旋轉的角度差異很大, 通道不再相近。回音的延遲越長, 通道隨頻率的變化越快。

因此奇數 subcarrier 的通道以左右兩個偶數 subcarrier 的平均估計, 這個步驟稱為**內插** (interpolation)。

### Smoothing

偶數 subcarrier 的估計值包含雜訊。相鄰 subcarrier 的通道相近, 而雜訊彼此獨立, 因此對相鄰的估計值取加權平均時, 通道幾乎不變, 雜訊則部分抵消。這個步驟稱為**平滑** (smoothing)。

內插和平滑都是加權平均, 目的不同:

| | 平滑 | 內插 |
|---|---|---|
| 處理的 subcarrier | 偶數, 有 pilot | 奇數, 沒有 pilot |
| 目的 | 降低估計值的雜訊 | 產生沒有量測的值 |
| 是否必要 | 否, 省略時誤差較大 | 是, 省略時奇數 subcarrier 沒有通道 |

> **Note**: 平滑的前提是通道在相鄰的 pilot 之間變化很小, 因此回音不可過長。目前回音的分散程度 (RMS delay spread) 約是 49 ns, 平滑造成的誤差是 -27 dB。增加到 75 ns 時, 誤差成為 -20 dB, 在 SNR = 16 dB 時不使用平滑的誤差較小。

## 3.2 Design Description

### Pilot Pattern

第 t 個 pilot symbol 中, TX 天線 t 傳送的值是:

```math
X(k) = \begin{cases} \sqrt{0.8}\,(1 - 3j), & k \bmod 4 = 0 \\ \sqrt{0.8}\,(3 - j), & k \bmod 4 = 2 \\ 0, & k \text{ is odd} \end{cases}
```

每個 pilot 的能量是 8。資料 symbol 的每個 subcarrier 有 4 根天線, 每根的能量是 1, 合計是 4。Pilot 只使用一半的 subcarrier, 平均能量也是 4, 因此兩種 symbol 的發射功率相同。

### Algorithm

每個 pilot symbol 的運算分為 3 個步驟, 如 Fig. 3-3 所示。4 根 RX 天線的算法相同且彼此獨立, 以下以一根天線說明。

<div align="center">

![Fig. 3-3](fig/che_steps.svg)

**Fig. 3-3** CHE 的 3 個步驟, 粗框是 s(4) 和 h(5) 的例子

</div>

**(1) Divide**: 在偶數 subcarrier, 將接收值除以 pilot:

```math
g(k) = \frac{Y(k)}{X(k)} = \frac{Y(k)\,X^{\ast}(k)}{8}, \qquad k = 0, 2, \dots, 254
```

這個步驟不需要除法器和複數乘法器。Pilot 的實部和虛部只有 1 和 3 兩種大小, 因此乘法以移位和加法完成 (3a = 2a + a)。例如 k mod 4 = 0 時:

```math
Y\,(1 + 3j) = (Y_r - 3Y_i) + j\,(3Y_r + Y_i)
```

最後乘以固定的常數 0.1118 (= √0.8 / 8)。

**(2) Smooth**: 以左右相鄰的 pilot 進行加權平均, 權重是 1、2、1:

```math
s(k) = \frac{g(k-2) + 2g(k) + g(k+2)}{4}, \qquad k = 2, 4, \dots, 252
```

k = 0 和 k = 254 只有一側有相鄰的 pilot, 因此不進行平滑: s(0) = g(0), s(254) = g(254)。

**(3) Interpolate**: 偶數 subcarrier 直接輸出, 奇數 subcarrier 取左右的平均:

```math
h(k) = s(k) \quad (k\ \text{even}), \qquad h(k) = \frac{s(k-1) + s(k+1)}{2} \quad (k\ \text{odd})
```

### A Small Example

以 k = 4、一根 RX 天線說明步驟 (1)。假設實際的通道是 h = 0.5 + 0.5j, 沒有雜訊:

1. k mod 4 = 0, 因此 TX 傳送 √0.8 (1 - 3j), RX 收到 Y = h X = 1.789 - 0.894j。
2. 乘以 (1 + 3j)。實部是 1.789 - 3 x (-0.894) = 4.472, 虛部是 3 x 1.789 + (-0.894) = 4.472。
3. 乘以 0.1118, 得到 g(4) = 0.5 + 0.5j, 等於實際的通道。

### Noise Reduction of Smoothing

彼此獨立的雜訊經過加權平均之後, 能量乘以權重平方的總和。令每個 g 的雜訊能量為 1:

| | 權重 | 雜訊的能量 |
|---|---|:---:|
| 不平滑, 偶數 k | 1 | 1 |
| 不平滑, 奇數 k | 1/2, 1/2 | 1/4 + 1/4 = 0.5 |
| 平滑, 偶數 k | 1/4, 2/4, 1/4 | 1/16 + 4/16 + 1/16 = 0.375 |
| 平滑, 奇數 k | 1/8, 3/8, 3/8, 1/8 | (1 + 9 + 9 + 1) / 64 = 0.3125 |

最後一列的權重由相鄰的兩個 s 代入步驟 (3) 展開得到。偶數和奇數各佔一半, 因此平均的雜訊能量由 0.75 降為 0.34, 相當於減少 3.4 dB。

權重採用 1、2、1 而不是 1、1、1, 原因有兩項: 中央的估計值與該 subcarrier 的通道最接近, 應有最大的權重; 權重的總和是 4, 除法只需要移動小數點。

Fig. 3-4 是一個模擬的例子。橘點是步驟 (1) 的結果, 受雜訊影響而偏離實際的通道。經過平滑和內插之後, 藍線與實際的通道較為接近。

<div align="center">

![Fig. 3-4](fig/che_example.svg)

**Fig. 3-4** 通道估計的例子, SNR = 16 dB, 只畫 h00 的實部

</div>

### Performance

`CHE` 的準確度以 **H 的誤差**衡量, 即估計值與實際 **H** 的差異。這個指標只與 `CHE` 有關, 不受後續模組影響:

```math
\text{error} = 10\log_{10} \frac{\text{average of } |\hat{h} - h|^2}{\text{average of } |h|^2}\ \text{dB}
```

數值越低表示越準確。-20 dB 代表誤差的能量是 **H** 的 1%。結果如 Fig. 3-5 所示。

<div align="center">

![Fig. 3-5](fig/che_error.svg)

**Fig. 3-5** CHE 的誤差, 紅線只使用步驟 1 和 3, 藍線使用步驟 1、2、3

</div>

- **紅線**: 誤差主要來自雜訊, 因此 SNR 每增加 1 dB, 誤差減少約 1 dB。
- **藍線 (採用)**: 平滑抵消部分雜訊。SNR = 16 dB 時, 誤差由 -20.2 dB 降為 **-22.0 dB**。

模擬結果與上述計算一致。Pilot 的能量是 8, 因此 g 的雜訊能量是 σ² / 8 = 0.1005 / 8, 即 -19.0 dB。不使用平滑時乘以 0.75, 得到 -20.3 dB。使用平滑時乘以 0.34, 得到 -23.6 dB, 加上平滑本身的誤差 -27.1 dB, 合計是 -22.0 dB。

平滑本身的誤差來自通道在相鄰 pilot 之間的變化。沒有雜訊時, 誤差仍有 -27.1 dB, 即圖中的虛線, 因此 SNR 超過約 20 dB 時, 不使用平滑的誤差較小。本系統的工作點在 16 dB 附近, 因此採用平滑, 硬體成本是數個加法器。

### Word Length

輸入 **y** 和輸出 **H** 的位寬由模擬決定。整數 bits 由訊號的範圍決定, **y** 是 3 個, **H** 是 2 個。小數 bits 的決定方法是由浮點模型開始, 每次只捨入一個訊號, 觀察 **H** 的誤差增加量。SNR 是 16 dB, 誤差增加的上限訂為 0.2 dB, 估計相當於整個系統所需的 SNR 增加約 0.04 dB。結果如 Fig. 3-6 所示, 綠色在上限以內, 紅色超過上限, 虛線是選定的格式。

<div align="center">

![Fig. 3-6](fig/che_width.svg)

**Fig. 3-6** CHE 的位寬和 H 的誤差

</div>

| 訊號 | 選定的格式 | Bits | **H** 的誤差增加 |
|---|:---:|:---:|:---:|
| 輸入 **y** | S3.5 | 9 | 0.013 dB |
| 輸出 **H** | S2.6 | 9 | 0.028 dB |
| 兩者同時捨入 | | | **0.042 dB** |

在選定的格式上再增加 1 個 bit, 誤差只改善約 0.02 dB 或更少。兩者同時捨入時誤差增加 0.042 dB, 上限的其餘部分保留給 RTL 內部計算的誤差, 即 3.4 的規則 9。

單獨考慮 `CHE` 時, **y** 採用 S3.4 已符合上限。但是資料 symbol 使用相同的輸入, 而 [4.4](04_qrd.md#44-word-length) 的分析顯示 S3.4 的損失是 S3.5 的 4 倍以上, 因此採用 S3.5。

### Hardware Architecture

`CHE` 的硬體架構如 Fig. 3-7 所示。黑線是資料, 藍線是控制訊號, 灰色數字是 bit 數。

4 根 RX 天線**共用一組運算電路**, 每個 cycle 處理一根天線。輸入的間隔至少是 5 cycles, 而且只有偶數 k 有 pilot, 因此每 **10 cycles** 最多輸入一個 pilot。一個 pilot 對應兩個 subcarrier 的輸出 (一個奇數、一個偶數), 每個有 4 根天線, 共需 2 x 4 = **8 cycles**, 小於 10 cycles。

<div align="center">

![Fig. 3-7](fig/che_block.svg)

**Fig. 3-7** CHE 的硬體架構

</div>

- **Input Register**: 同時接收 4 根天線的 **y**, 之後每個 cycle 輸出一根天線的值。
- **Remove Pilot 的 DFF**: 4 根天線輪流使用同一組電路, 因此同一根天線的前一個 pilot 在 4 個 cycle 之前, 由 4 個串接的 register (圖中的 4 DFF) 儲存。
- **Smooth 的 DFF**: 前 4 個 cycles 計算奇數 k, 使用 S(k-2) 和 S(k) 的平均。後 4 個 cycles 計算偶數 k, 只需要 S(k), 因此重複使用已儲存的 4 個 S(k)。
- **Output**: 前 3 根天線的結果暫存於 DFF, 第 4 根完成後 4 個值同時輸出。

以輸入 pilot y(8) 為例, 接下來的 8 cycles 計算 **H**(5) 和 **H**(6)。平滑 s(6) 需要 g(8), 因此輸入 k 時計算的是 k - 3 和 k - 2:

| Cycle | 天線 | 運算 |
|:---:|:---:|---|
| 0 到 3 | 0、1、2、3 | 計算 g(8) 和 s(6) = (g(4) + 2g(6) + g(8)) / 4, 輸出 h(5) = (s(4) + s(6)) / 2 |
| 4 到 7 | 0、1、2、3 | 使用已儲存的 s(6), 輸出 h(6) = s(6) |

共用電路之後, 加減法電路由 4 份減少為 1 份, 儲存資料的 register 由 728 bits 減少為 554 bits。

平滑的除以 4 和內插的除以 2 只需要移動小數點, 因此這兩級只有加法。邊緣的 subcarrier 不進行平滑, 其值乘以 4; 偶數 subcarrier 不進行內插, 其值乘以 2, 使小數點的位置一致。

常數 0.1118 在最後一級相乘, 以 229 / 2048 近似。229 = 256 - 32 + 4 + 1, 因此只需要移位和加減, 不需要乘法器。乘積加上 4096 再右移 13 bits, 即捨入為 S2.6 的輸出。

### H Memory

一個 pilot symbol 只產生 **H** 的一個 column, 因此結果存入 **H memory**, 直到 4 個 column 齊全。H memory 位於 `CHE` 外部, 位置見 [Fig. 2-1](02_architecture.md#21-system-flow)。每格儲存一個 column, 包含 4 個複數, 每個 18 bits, 共 72 bits, 因此總容量是:

```math
4\ \text{columns} \times 255\ \text{subcarriers} \times 72\ \text{bits} = 73440\ \text{bits}
```

`QRD` 每 2 cycles 讀取一格, 即 400 MHz 的 1 cycle。前 3 個 column 在先前的 pilot symbol 已經存入, 因此第 4 個 column 的 **H**(k) 寫入之後, `QRD` 即可開始計算該 k, 不需要等待整個 symbol 結束。

H memory 使用 **single-port** SRAM。以 400 MHz 計算, `QRD` 每 8 cycles 讀取 4 格, `CHE` 至少間隔 4 cycles 才寫入一格, 因此讀寫可以分時進行。兩者同時要求存取時, `QRD` 的讀取優先, `CHE` 的結果暫存於一個 register, 最多等待 4 cycles。仍有結果等待寫入時, `QRD` 延後 1 cycle 開始讀取下一個矩陣。

### Input

輸入訊號與 [2.8](02_architecture.md#28-top-module-interface) 相同, 另有 `in_tx` 表示目前的 pilot symbol 編號 (範圍 0 到 3), 也就是傳送 pilot 的 TX 天線編號, 由 [Fig. 2-1](02_architecture.md#21-system-flow) 的 symbol counter 產生。`CHE` 只接收每個 frame 前 4 個 **pilot symbol**, 資料 symbol 不輸入 `CHE`。

每個 pilot symbol 透過 `in_valid` 依序輸入 **256 筆** **y**(k) (`in_k` = 0 到 255, 每筆包含 4 根 RX 天線的複數值), 相鄰兩筆 `in_valid` **至少間隔 5 cycles** (不是每個 cycle 輸入一筆)。其中只有 **128 個偶數 subcarrier** (`in_k` = 0, 2, ..., 254) 帶有有效 pilot; 所有奇數 `in_k` (包含 255) 直接忽略, 不進入運算。

### Output

每個 pilot symbol 的 128 個有效 pilot 經由除 pilot、平滑與線性內插後, 輸出 **255 筆** (`out_k` 依序為 0 到 254), 相鄰兩筆 `out_valid` **至少間隔 4 cycles**。`k` = 255 右側沒有 pilot 無法內插, 因此不輸出。每筆 `out_h` 包含 4 根 RX 天線的值, 即 **H**(k) 的第 `out_tx` 個 column。

4 個 pilot symbol 合計輸入 4 x 256 = 1024 筆 (含 512 個有效 pilot), 輸出 4 x 255 = 1020 個 column, 存入外部 H memory 後湊齊 **255 個完整的 4x4 矩陣** **H**(0) 到 **H**(254)。整個 frame 的輸出順序是先掃完所有 subcarrier 的同一個 column, 再進行下一個 column:

- **Pilot symbol 0 (`out_tx` = 0)**: 先算出 `k` = 0 到 254 所有 subcarrier 的 column 0, 存入 H memory。
- **Pilot symbol 1 (`out_tx` = 1)**: 再算出 `k` = 0 到 254 所有的 column 1, 存入 H memory。
- **Pilot symbol 2 (`out_tx` = 2)**: 算出 `k` = 0 到 254 所有的 column 2, 存入 H memory。
- **Pilot symbol 3 (`out_tx` = 3)**: 依序算出 `k` = 0 到 254 的 column 3; 每寫入一個 `k` 的 column 3, 該 `k` 的 4 個 column 即齊全, `QRD` 馬上可以讀出該 `k` 的 column 0 到 3 開始分解, 不需要等待整個 pilot symbol 結束。

平滑和內插都使用右側的 pilot, 例如 h(5) 需要 g(8), 因此輸出晚於輸入。最後的 h(253) 和 h(254) 之後沒有新的 pilot, 由 `Control` 在輸入 k = 254 的 8 cycles 之後再執行一輪運算, 完成輸出。

## 3.3 I/O Specification

| Signal name | Direction | Bit width | Definition |
|---|---|:---:|---|
| `clk` | input | 1 | 400 MHz clock. |
| `rst_n` | input | 1 | Asynchronous active-low reset. |
| `in_valid` | input | 1 | Pilot symbol 的 `in_tx`、`in_k`、`in_y` 有效時為 high. |
| `in_tx` | input | 2 | Pilot symbol 編號, 範圍 [0, 3]. |
| `in_k` | input | 8 | Subcarrier 編號, 範圍 [0, 255]. |
| `in_y_re [0:3]` | input | 9 x 4 | y(k) 的實部, index 是 RX 天線編號, S3.5. |
| `in_y_im [0:3]` | input | 9 x 4 | y(k) 的虛部, S3.5. |
| `out_valid` | output | 1 | `out_tx`、`out_k`、`out_h` 有效時為 high. |
| `out_tx` | output | 2 | **H** 的 column 編號, 範圍 [0, 3]. |
| `out_k` | output | 8 | Subcarrier 編號, 範圍 [0, 254]. |
| `out_h_re [0:3]` | output | 9 x 4 | **H**(k) 第 `out_tx` 個 column 的實部, index 是 RX 天線編號, S2.6. |
| `out_h_im [0:3]` | output | 9 x 4 | 同上, 虛部. |

## 3.4 Specifications

1. Module name: `CHE`。
2. Reset 是 **asynchronous**、**active-low**。Reset 後所有輸出必須為 **0**。
3. `in_valid` 只在 pilot symbol 為 high。每個 frame 的 `in_tx` 依序是 **0、1、2、3**, 在同一個 symbol 內不變。
4. 輸入的順序和時間依照 [2.10](02_architecture.md#210-specifications) 的規則: 相鄰兩筆 `in_valid` 至少間隔 **5 cycles**, 且無法要求輸入暫停。
5. `in_k` 是**奇數**時 (包含 255), `in_y` 不可影響輸出結果。
6. 每個 pilot symbol 的 `out_valid` 為 high 共 **255 cycles**, `out_k` 依序為 0 到 254。相鄰兩筆 `out_valid` 至少間隔 **4 cycles**。
7. `out_valid` 為 low 時, `out_tx`、`out_k`、`out_h` 必須為 **0**。
8. 從輸入 `in_k` = 254 到輸出 `out_k` = 254, 最多 **24 cycles**。
9. `out_h` 的最大誤差是 **1 LSB**, 平均誤差是 **0.5 LSB** (1 LSB = 1/64, 算法見 [2.7](02_architecture.md#27-allowed-error))。

誤差全部達到上限時, 3.2 的 **H** 誤差增加 0.18 dB。

## 3.5 Sample Waveform

以 P1 (`in_tx` = 1) 為例, `CHE` 的輸入和輸出如 Fig. 3-8 所示。輸入每 5 cycles 一筆, 斜線代表 unknown。

<div align="center">

![Fig. 3-8](fig/che_wave.svg)

**Fig. 3-8** CHE 的輸入和輸出

</div>

---

[目錄](SPEC.md) | 上一章: [Chapter 2. System Architecture](02_architecture.md) | 下一章: [Chapter 4. QR Decomposition](04_qrd.md)
