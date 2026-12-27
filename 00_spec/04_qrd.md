[目錄](SPEC.md) | 上一章: [Chapter 3. Channel Estimation](03_che.md) | 下一章: [Chapter 5. MIMO Detector](05_mimo_det.md)

# Chapter 4. QR Decomposition

本章說明將 **H** 分解為 **Q** 和 **R** 的方法, 使後續的搜尋可以逐一決定 4 個未知的符號。

- **輸入**: [第 3 章](03_che.md)的 **H**(k), 以及資料 symbol 的 **y**(k)。
- **輸出**: **R**(k) 和 **Q**<sup>H</sup>**y**(k), 由[第 5 章](05_mimo_det.md)的 `MIMO_DET` 使用。
- **模組**: `QRD` 計算 **Q** 和 **R**, 每個 frame 計算一次。`QHY` 計算 **Q**<sup>H</sup>**y**, 每筆 **y** 計算一次。

## 4.1 Preliminary

### QR Decomposition

得到 **H** 之後, **y** = **Hx** + **n** 的未知數是 **x** 的 4 個符號。每個符號有 16 種可能, 因此共有 16<sup>4</sup> = 65536 種組合。直接計算每種組合的誤差, 並且對每個 subcarrier 重複, 所需的運算量在硬體上不可行。

若矩陣對角線以下的值都是 0, 則可以逐一求解。如 Fig. 4-1 右側所示, 最下面一列只包含未知數 x3, 可以先求出, 再代入上一列求 x2, 依序向上。

<div align="center">

![Fig. 4-1](fig/qr_solve.svg)

**Fig. 4-1** 乘以 Q 的共軛轉置之後, 可以由最下面一列開始求解

</div>

對角線以下都是 0 的矩陣稱為**上三角矩陣**。將 **H** 表示為 **Q** 和上三角矩陣 **R** 的乘積, 稱為 **QR decomposition (QRD)**:

```math
\mathbf{H} = \mathbf{Q}\mathbf{R}, \qquad \mathbf{Q}^{H}\mathbf{Q} = \mathbf{I}
```

**Q**<sup>H</sup> 是 **Q** 的共軛轉置, **I** 是單位矩陣。將 **y** 乘以 **Q**<sup>H</sup> 之後, 式中只剩下 **R**:

```math
\tilde{\mathbf{y}} = \mathbf{Q}^{H}\mathbf{y} = \mathbf{R}\mathbf{x} + \mathbf{Q}^{H}\mathbf{n}
```

以下將第 i 列稱為 **layer i**, 求解的順序是 layer 3、2、1、0。

### A Small Example

以 [1.3](01_system_model.md#13-mimo) 的 2x2 系統為例, 通道和接收值是:

```math
\mathbf{H} = \begin{bmatrix} 3 & 1 \\ 4 & 2 \end{bmatrix}, \qquad \mathbf{y} = \begin{bmatrix} 2 \\ 2 \end{bmatrix}
```

**(1) 分解**: 第一個 column 是 (3, 4), 長度是 5。將其旋轉到水平方向, 成為 (5, 0)。這個旋轉的矩陣即是 **Q**<sup>H</sup>, 同時作用於第二個 column:

```math
\mathbf{Q}^{H} = \begin{bmatrix} 0.6 & 0.8 \\ -0.8 & 0.6 \end{bmatrix}, \qquad \mathbf{R} = \mathbf{Q}^{H}\mathbf{H} = \begin{bmatrix} 5 & 2.2 \\ 0 & 0.4 \end{bmatrix}
```

左下角成為 0。右上角的 2.2 是 0.6 x 1 + 0.8 x 2。

**(2) 旋轉 y**: 對 **y** 進行相同的旋轉, 得到 (0.6 x 2 + 0.8 x 2, -0.8 x 2 + 0.6 x 2) = (2.8, -0.4)。

**(3) 由下而上求解**: 最下面一列只包含 x1, 因此 x1 = -0.4 / 0.4 = **-1**。代入上一列, 5 x0 + 2.2 x (-1) = 2.8, 因此 x0 = **1**。結果與 1.3 傳送的 (1, -1) 相同。

三個步驟分別對應到 `QRD`、`QHY` 和 `MIMO_DET`。步驟 (1) 只與 **H** 有關, 每個 frame 計算一次。步驟 (2) 和 (3) 對每筆 **y** 計算一次。

### Comparison with the Inverse Matrix

另一種求解的方法是將 **y** 乘以 **H** 的反矩陣, 但是雜訊會同時放大。以上例的 **H** 計算:

```math
\mathbf{H}^{-1} = \begin{bmatrix} 1 & -0.5 \\ -2 & 1.5 \end{bmatrix}
```

雜訊乘以反矩陣之後, 能量乘以每一列的平方和: 第一列是 1 + 0.25 = 1.25 倍, 第二列是 4 + 2.25 = **6.25 倍**, 因此 x1 的錯誤率明顯增加。**H** 的 column 越接近平行, 放大的倍數越大。

**Q**<sup>H</sup> 是旋轉, 不改變向量的長度。每一列的平方和是 0.36 + 0.64 = 1, 因此雜訊的能量不變。

逐層求解的限制是錯誤會傳遞: x1 錯誤時, 錯誤的值代入上一列, x0 也可能錯誤。因此[第 5 章](05_mimo_det.md)的方法不只採用第一組答案, 而是搜尋多組候選的答案。

## 4.2 Design of QRD

### Algorithm

`QRD` 由左至右處理每個 column, 共 4 個 round, 如 Fig. 4-2 所示。Round i 以旋轉將 column i 在對角線以下的值化為 0, 並將對角線化為非負的實數。相同的旋轉同時作用於右側的其他 column。

- 藍色框是該 round 處理的 column。
- 灰色的 x 在後續的 round 仍會改變, 橘色是 **R** 的最終結果。Round i 完成之後, **R** 的第 i 列即確定。

<div align="center">

![Fig. 4-2](fig/qrd_steps.svg)

**Fig. 4-2** 4 個 round 將 H 化為 R

</div>

**Q**<sup>H</sup> 不需要另外計算。所有旋轉的乘積等於 **Q**<sup>H</sup>, 因此將單位矩陣 **I** 放在 **H** 的右側, 進行相同的旋轉, **H** 成為 **R** 時, **I** 即成為 **Q**<sup>H</sup>。以 4.1 的例子表示:

```math
\left[ \begin{array}{cc|cc} 3 & 1 & 1 & 0 \\ 4 & 2 & 0 & 1 \end{array} \right] \ \rightarrow \ \left[ \begin{array}{cc|cc} 5 & 2.2 & 0.6 & 0.8 \\ 0 & 0.4 & -0.8 & 0.6 \end{array} \right]
```

### CORDIC

旋轉是將兩個值 (a, b) 視為平面上的向量, 旋轉到水平方向, 使第二個值成為 0。直接計算需要 cos 和 sin, 以及 4 次乘法, 其中 cos 和 sin 又需要除法和開根號, 硬體成本高。

**CORDIC** (Coordinate Rotation Digital Computer) 將一個角度分解為一系列固定的小角度, 依序旋轉。第 i 次迭代的角度是 arctan(2<sup>-i</sup>), 即 45、26.6、14.0、7.1 度, 依此類推。採用這些角度時, 旋轉只需要乘以 2<sup>-i</sup>, 在硬體中是右移 i 個 bits:

```math
x' = x + d \cdot 2^{-i} y, \qquad y' = y - d \cdot 2^{-i} x
```

d 是旋轉的方向, +1 是順時針, -1 是逆時針。旋轉到水平方向時, 方向由 y 的正負號決定: y 為正時順時針旋轉, 為負時逆時針旋轉。以 (3, 4) 為例, 正確的結果是長度 5、角度 53.13 度:

| i | 角度 | 方向 | 旋轉後的 x | 旋轉後的 y | 累計的角度 |
|:---:|:---:|:---:|:---:|:---:|:---:|
| 0 | 45.00 | 順 | 7.000 | 1.000 | 45.00 |
| 1 | 26.57 | 順 | 7.500 | -2.500 | 71.57 |
| 2 | 14.04 | 逆 | 8.125 | -0.625 | 57.53 |
| 3 | 7.13 | 逆 | 8.203 | 0.391 | 50.40 |
| 4 | 3.58 | 順 | 8.228 | -0.122 | 53.98 |
| 5 | 1.79 | 逆 | 8.231 | 0.135 | 52.19 |
| ... | | | | | |
| 13 | 0.01 | | 8.234 | -0.001 | 53.13 |

y 收斂到 0, 累計的角度收斂到 53.13 度。x 是 8.234 而不是 5, 原因是上式省略了 cos, 每次迭代都使長度增加。14 次迭代之後, 長度的倍數固定是 **1.647**, 與旋轉的方向無關, 因此最後乘以常數 0.607 補償: 8.234 x 0.607 = 5.00。

CORDIC 有兩種模式, 如 Fig. 4-3 所示:

- **Vectoring**: 將 (a, b) 旋轉到水平方向, 並記錄旋轉的角度。
- **Rotation**: 以記錄的角度旋轉另一組值 (c, d)。

硬體不需要計算角度的數值, 只需要記錄每次迭代的方向, 共 14 bits, 以及 1 bit 表示是否先旋轉 180 度 (見 [CORDIC PE](#hardware-architecture))。Rotation 模式依照相同的方向旋轉, 因此角度完全相同。

<div align="center">

![Fig. 4-3](fig/cordic.svg)

**Fig. 4-3** CORDIC 的兩種模式

</div>

**H** 的值是複數, 因此將一個值化為 0 需要兩個步驟:

1. **Make real**: 以一個複數的實部和虛部作為 (a, b), 旋轉為非負的實數。同一列的其他值旋轉相同的角度。
2. **Make zero**: 以上下兩列的實數作為 (a, b), 旋轉之後下列的值成為 0。這兩列的其他值旋轉相同的角度, 先處理實部, 再處理虛部。

例如同一個 column 的兩個值是 3+4j 和 5+12j。Make real 將其化為 5 和 13, make zero 再將 (5, 13) 化為 (13.93, 0)。

每個 round 先對該 round 的每一列進行 make real, 再將對角線所在的列依序與下方的每一列進行 make zero。一個矩陣所需的角度數目是:

| Round | Make real | Make zero |
|:---:|:---:|:---:|
| 0 | 4 | 3 |
| 1 | 3 | 2 |
| 2 | 2 | 1 |
| 3 | 1 | 0 |
| **合計** | **10** | **6** |

> **Note**: Make zero 的實部和虛部必須使用**相同的角度**。使用不同的角度也能將 **H** 的值化為 0, 但是 **y** 的實部是 Re(**H**)Re(**x**) - Im(**H**)Im(**x**), 兩項已經合併為一個數值, 無法分別旋轉, 因此 **y** 與 **R** 不再對應。

### Hardware Architecture

`QRD` 的硬體架構如 Fig. 4-4 所示, 採用 **systolic array**: 由多個相同的運算單元組成, 資料依序由一個單元傳送到相鄰的單元, 每個單元只執行固定的運算。這種架構是 [2.2](02_architecture.md#22-throughput-latency-and-clock) 的 pipeline, 前一個矩陣尚未完成時, 下一個矩陣即可開始輸入。每個單元只與相鄰的單元連接, 接線短, 有利於提高 clock 的頻率。

本設計的運算單元是 **CORDIC PE** (Processing Element), 共 16 個, 對應上表的 10 個 make real 和 6 個 make zero。

<div align="center">

![Fig. 4-4](fig/qrd_block.svg)

**Fig. 4-4** QRD 的硬體架構

</div>

- **橘色**是 make real, **紫色**是 make zero。兩者使用相同的 CORDIC PE, 差別在於輸入的兩個值。
- 每列對應一條直線, Row 0 到 Row 3 由上方輸入。Make zero 將上列的結果傳送到右側, 與下一列進行 make zero; 將下列的結果向下傳送到下一個 round。
- **灰藍色**的 Delay 使資料延遲一個 PE 的 latency, 使上下兩列同時到達 make zero。
- **綠色**是輸入和輸出的 4 列。輸出前捨入為 9 bits, 並將先完成的列延遲, 使 4 列在同一個 cycle 輸出。這個部分未畫在圖中。

**資料順序**: **H** 每次輸入一個 column, 之後是 **I** 的 4 個 column, 因此一個矩陣有 8 個 column。Round i 的角度由 column i 決定: column i 經過時, PE 以 vectoring 模式求出並記錄角度, 其後的 column 以 rotation 模式旋轉相同的角度。Column i 之前的 column 在該列已經是 0, 旋轉之後仍然是 0。

以 round 1 的一個 PE 為例: column 0 在該列是 0, 不受旋轉影響; column 1 以 vectoring 模式決定方向; column 2、3 和 **I** 的 4 個 column 使用記錄的方向旋轉。下一個矩陣的 column 1 到達時, 更新為新的方向。

Fig. 4-5 以一個矩陣為例, 顯示 8 個 column 通過 16 個 PE 的過程。A 到 D 是 **H** 的 4 個 column, W 到 Z 是 **I** 的 4 個 column, 字母後的數字是列編號, 例如 B2 是 column 1 在 Row 2 的值。PE 下方的文字是目前的模式和角度。

<div align="center">

![Fig. 4-5](fig/qrd_array.webp)

**Fig. 4-5** 一個矩陣通過 systolic array 的過程

</div>

動畫的一個 step 代表資料通過一個 PE, 且每個 step 輸入一個 column。實際的 PE 需要 9 cycles, 每 2 cycles 輸入一個 column, 因此同一個 PE 內同時有多個 column 位於不同的 pipeline 級。[09_html/QRD.html](../09_html/QRD.html) 是相同動畫的互動版本, 下載後以瀏覽器開啟, 可以暫停、逐步播放, 或只顯示一個 column 的路徑。

**Throughput**: Make zero 先處理實部, 再處理虛部, 因此每 2 cycles 輸入一個 column, 一個矩陣需要 8 x 2 = **16 cycles**。

**Clock**: `QRD` 使用 **800 MHz**, 其 2 cycles 等於 400 MHz 的 1 cycle。H memory 和 QR memory 使用 400 MHz, 每個 cycle 存取一格, 與 `QRD` 的速度一致。

**CORDIC PE**: 第 1 級將指向左側的向量先旋轉 180 度, 因為 CORDIC 的迭代最多只能旋轉約 99 度。其後是 14 次迭代, 每 2 次使用一級 register, 共 7 級。最後一級乘以 0.607。因此一個 PE 的 latency 是 1 + 7 + 1 = **9 cycles**。

**Latency**: Row 3 的路徑最長, 是 9 個 PE 的 latency, 另有 6 級 register (輸入、輸出, 以及 4 次合併實部和虛部)。從第一個 column 輸入到第一個 column 輸出是:

```math
9 \times 9 + 6 = 87\ \text{cycles}
```

合成結果達不到 800 MHz 時, 可以改為每次迭代使用一級 register, 一個 PE 成為 16 cycles, 總 latency 成為 150 cycles。若限制頻率的是乘以 0.607 的一級, 可以將乘法分為兩級。兩種修改都不影響 throughput, 仍然是每 16 cycles 一個矩陣。

### Timing in a Frame

從第一個矩陣輸入到第 255 個矩陣輸出完畢, 需要:

```math
254 \times 16 + 87 + 14 = 4165\ \text{cycles}
```

其中 14 是同一個矩陣的第一個到最後一個 column 的間隔。在 800 MHz 下是 5.2 µs, 大於一個 symbol 的 4 µs。這段時間每個 frame 只發生一次, 實際的限制是每筆資料 **y**(k) 到達時, 相同 k 的 **Q** 和 **R** 必須已經完成。因此最後一個 pilot symbol 的 **H**(k) 寫入 H memory 之後, `QRD` 立即開始計算該 k。

檢查如下。**y** 平均輸入時, 每 4 µs / 256 = 15.6 ns 有一個 k, 而 `QRD` 計算一個矩陣需要 16 cycles = 20 ns, 因此計算逐漸落後, 到最後一個 k 時約落後 1.1 µs。資料 symbol 的 **y**(k) 比最後一個 pilot symbol 的 **y**(k) 晚 4 µs, 因此第一個資料 symbol 所需的 **Q** 和 **R** 至少提早約 2.7 µs 完成。最不利的情況是最後一個 pilot symbol 的 **y** 較晚輸入, 而第一個資料 symbol 的 **y** 以最小間隔輸入, 此時仍然提早約 1.2 µs。

### QR Memory

`QRD` 的輸出存入 QR memory, 供後續 16 個資料 symbol 重複使用。固定為 0 的值不儲存, 因此每個 subcarrier 是 432 bits:

| 內容 | 大小 |
|---|---|
| **R** | 對角線 4 個實數和右上角 6 個複數, 共 16 個值 x 9 bits = 144 bits |
| **Q**<sup>H</sup> | 16 個複數 x 18 bits = 288 bits |

總容量是:

```math
255\ \text{subcarriers} \times 432\ \text{bits} = 110160\ \text{bits}
```

**Q**<sup>H</sup> 由 `QHY` 讀取, **R** 由 `MIMO_DET` 讀取, 因此分為兩塊 memory。兩條 lane 各自讀取, 因此每條 lane 各有一組, 儲存該 lane 的 subcarrier, 最多 128 個。兩者都使用 400 MHz 的 single-port SRAM:

| Memory | 大小 | 一格的內容 |
|---|---|---|
| **Q**<sup>H</sup> | 每條 lane 512 x 72 bits | 一個 column, 每個 subcarrier 使用 4 格 |
| **R** | 每條 lane 512 x 36 bits | 四分之一個 **R**, 每個 subcarrier 使用 4 格 |

寫入優先於讀取。以 400 MHz 計算的使用率如下:

- **寫入**: `QRD` 每 8 cycles 完成一個矩陣, 輪流寫入兩條 lane, 其中 4 cycles 寫入 **R**, 4 cycles 寫入 **Q**<sup>H</sup>。因此 `QRD` 運算期間, 每塊 memory 有 25% 的 cycles 用於寫入。
- **讀取**: 每筆 **y** 讀取 4 格, 平均每 13.1 cycles 一筆, 約佔 30%。

**R** 的 4 個 column 分別有 9、27、45 和 63 bits, 而 **R** memory 的一格是 36 bits, 因此寫入前重新排列為 4 格:

| 格 | 內容 | 寫入的時間 |
|:---:|---|---|
| 0 | r00、r01、r11 | 收到 column 1 |
| 1 | r02、r12 | 收到 column 2 |
| 2 | r03、r13 | 收到 column 3 |
| 3 | r22、r23、r33 | 下一個 cycle, 此時 `QRD` 已開始輸出 **Q**<sup>H</sup> |

尚未寫入的值暫存於一個 36 bits 的 register。讀取時依序讀出 4 格, 組成完整的 **R** 之後輸入 `MIMO_DET`。

## 4.3 Design of QHY

### Operation

`QHY` 計算 4x4 矩陣和向量的乘積, 共 16 次複數乘法。在 1.6 GHz 下, 一條 lane 平均每 52 cycles 處理一筆 **y**, 因此使用 **1 個複數乘法器** (4 個實數乘法器) 依序計算。計算的順序是每次處理 **Q**<sup>H</sup> 的一個 column:

```math
\tilde{\mathbf{y}} = \mathbf{q}_0 y_0 + \mathbf{q}_1 y_1 + \mathbf{q}_2 y_2 + \mathbf{q}_3 y_3
```

**q**<sub>j</sub> 是 **Q**<sup>H</sup> 的 column j, y<sub>j</sub> 是 RX 天線 j 的接收值。每個 cycle 計算一個 row, 因此一個 column 需要 **4 cycles**, 等於 QR memory 在 400 MHz 的 1 個 cycle。4 個 column 的結果相加即為輸出, 一筆至少需要 **16 cycles**。

中間的乘法和加法保留全部的 bits, 只在輸出時捨入為 S3.6, 超出範圍時飽和。從最後一個 column 輸入到輸出是 **8 cycles**。

### y Memory

**y** 到達時, 對應的 **Q** 已經完成 ([Timing in a Frame](#timing-in-a-frame)), 因此 **y** 不需要等待 **Q**。y memory 的用途是處理 `MIMO_DET` 前方的 FIFO 已滿的情況: 此時 `QHY` 停止運算, 尚未處理的 **y** 暫存於 y memory。

以時間模型模擬, **y** 每 5 cycles 輸入一筆時, SNR = 16 dB 最多使用 8 筆, 15 dB 最多使用 15 筆。因此容量採用 **16 筆**。

## 4.4 Word Length

位寬影響 QR memory 的大小, 以及輸入 `MIMO_DET` 的雜訊。將正確的 **x** 代入 [4.1](#qr-decomposition) 的 ỹ = **Rx** + **Q**<sup>H</sup>**n**, 等號兩側的差包含雜訊和捨入誤差:

```math
\text{noise} = \text{average of } \left| \tilde{\mathbf{y}} - \mathbf{R}\mathbf{x} \right|^2
```

這個值增加的 dB 數等於所需 SNR 增加的 dB 數, 因此作為比較位寬的指標。方法與 [3.2](03_che.md#word-length) 相同: 整數 bits 固定, 每次只捨入一個訊號, SNR 是 16 dB。上限訂為 0.05 dB, 輸入的 **H** 採用已選定的 S2.6。結果如 Fig. 4-6 所示。

<div align="center">

![Fig. 4-6](fig/qrd_width.svg)

**Fig. 4-6** QRD 和 QHY 的位寬和雜訊

</div>

| 訊號 | 選定的格式 | Bits | 雜訊增加 |
|---|:---:|:---:|:---:|
| `QHY` 的輸入 **y** | S3.5 | 9 | 0.005 dB |
| `QRD` 的輸出 **R** | S2.6 | 9 | 0.003 dB |
| `QRD` 的輸出 **Q**<sup>H</sup> | S0.8 | 9 | 0.001 dB |
| `QHY` 的輸出 **Q**<sup>H</sup>**y** | S3.6 | 10 | 0.001 dB |
| 四者同時捨入 | | | **0.011 dB** |

四者同時捨入時增加 0.011 dB, 上限的其餘部分保留給 CORDIC 和乘法的誤差, 即 4.6 的誤差上限。`QRD` 進行多次旋轉, 誤差會累積, 因此保留較大的容許誤差。

`QRD` 內部採用 **S5.15**, 共 21 bits, CORDIC 進行 **14 次**迭代:

- **整數 5 bits**: **H** 的一個 column 有 4 個複數, 實部和虛部的絕對值最大是 4, 因此長度最大是 11.3。旋轉不改變長度, 但是 CORDIC 乘以 0.607 之前是 1.647 倍, 即 18.6, 小於 32。
- **小數 15 bits**: 右移時超出的 bits 直接捨去, 每次迭代都產生誤差。以 76 萬個矩陣測試, 14 個小數 bits 時有 1 個矩陣的誤差超過上限, 15 個時全部符合。

## 4.5 I/O Specification

### Input

`QRD` 的 `in_valid` 為 high 時, 接收 **H**(k) 的一個 column, 格式與 `CHE` 的輸出相同。一個矩陣輸入 4 次, 順序是 column 0 到 3。單位矩陣由 `QRD` 內部產生。

`QHY` 的 `in_valid` 為 high 時, 接收 **Q**<sup>H</sup> 的一個 column 和相同 subcarrier 的 **y**(k), `in_col` 是 column 編號。一筆 **y** 輸入 4 次, 順序是 column 0 到 3。

### Output

`QRD` 每次輸出一個 column, `out_col` 是編號: 0 到 3 是 **R** 的 column 0 到 3, 4 到 7 是 **Q**<sup>H</sup> 的 column 0 到 3。

`QHY` 輸出 **Q**<sup>H</sup>**y**, 與 **R** 一起輸入 `MIMO_DET`。

### Signals

`QRD`:

| Signal name | Direction | Bit width | Definition |
|---|---|:---:|---|
| `clk` | input | 1 | 800 MHz clock. |
| `rst_n` | input | 1 | Asynchronous active-low reset. |
| `in_valid` | input | 1 | `in_k` 和 `in_h` 有效時為 high. |
| `in_k` | input | 8 | Subcarrier 編號, 範圍 [0, 254]. |
| `in_h_re [0:3]` | input | 9 x 4 | **H**(k) 的一個 column 的實部, index 是 row, S2.6. |
| `in_h_im [0:3]` | input | 9 x 4 | 同上, 虛部. |
| `out_valid` | output | 1 | 其他 output 有效時為 high. |
| `out_k` | output | 8 | Subcarrier 編號, 範圍 [0, 254]. |
| `out_col` | output | 3 | 0 到 3 是 **R** 的 column, 4 到 7 是 **Q**(k) 的共軛轉置的 column. |
| `out_re [0:3]` | output | 9 x 4 | 該 column 的實部, index 是 row。**R** 是 S2.6, **Q**(k) 的共軛轉置是 S0.8. |
| `out_im [0:3]` | output | 9 x 4 | 同上, 虛部. |

`QHY`:

| Signal name | Direction | Bit width | Definition |
|---|---|:---:|---|
| `clk` | input | 1 | 1.6 GHz clock. |
| `rst_n` | input | 1 | Asynchronous active-low reset. |
| `in_valid` | input | 1 | 其他 input 有效時為 high. |
| `in_col` | input | 2 | **Q**(k) 的共軛轉置的 column 編號, 範圍 [0, 3]. |
| `in_k` | input | 7 | Lane 內的 subcarrier 編號, 範圍 [0, 121]. |
| `in_y_re [0:3]` | input | 9 x 4 | **y**(k) 的實部, index 是 RX 天線, S3.5. |
| `in_y_im [0:3]` | input | 9 x 4 | 同上, 虛部. |
| `in_qh_re [0:3]` | input | 9 x 4 | 該 column 的實部, index 是 row, S0.8. |
| `in_qh_im [0:3]` | input | 9 x 4 | 同上, 虛部. |
| `out_valid` | output | 1 | `out_k` 和 `out_y` 有效時為 high. |
| `out_k` | output | 7 | Lane 內的 subcarrier 編號, 範圍 [0, 121]. |
| `out_y_re [0:3]` | output | 10 x 4 | **Q**(k) 的共軛轉置乘以 **y**(k) 的實部, index 是 layer, S3.6. |
| `out_y_im [0:3]` | output | 10 x 4 | 同上, 虛部. |

## 4.6 Specifications

1. Module name: `QRD` 和 `QHY`。
2. Reset 是 **asynchronous**、**active-low**。Reset 後所有輸出必須為 **0**。
3. `in_valid` 為 low 時, 其他 input 是 **unknown**, 不可使用。
4. `out_valid` 為 low 時, 其他 output 必須為 **0**。
5. `QRD` 每個 frame 輸入 **255 個**矩陣, `in_k` 依序為 0 到 254。一個矩陣的 4 個 column 依序輸入, `in_k` 相同。
6. `QRD` 同一個矩陣相鄰的兩個 column 固定間隔 **2 cycles**。相鄰兩個矩陣的第一個 column 至少間隔 **16 cycles**。
7. `QRD` 每個矩陣輸出 **8 個** column, `out_col` 依序為 0 到 7, 相鄰的兩個固定間隔 **2 cycles**。矩陣的順序與輸入相同。
8. `QRD` 從一個矩陣的第一個 column 輸入, 到第一個 column 輸出, 最多 **200 cycles** **(待定)**。
9. **R** 的左下角和對角線的虛部必須等於 **0**, 對角線的實部不可為負。
10. `QHY` 每筆 **y** 的 4 個 column 依序輸入, 4 次的 `in_k` 和 `in_y` 都相同。相鄰的兩個 `in_valid` 至少間隔 **4 cycles**, 包含相鄰兩筆 **y** 之間。
11. `QHY` 每輸入 4 個 column, 對應一個 `out_valid`, 順序與輸入相同。從 column 3 輸入到輸出, 最多 **16 cycles** **(待定)**。
12. 誤差的上限如下表, 算法見 [2.7](02_architecture.md#27-allowed-error)。**R** 和 **Q**<sup>H</sup> 是 `QRD` 的輸出。

| 檢查的值 | 比較的對象 | 最大誤差 | 平均誤差 | 1 LSB |
|---|---|:---:|:---:|:---:|
| **R** 的對角線和右上角 | Golden 的 **R** | 1 LSB | 0.5 LSB | 1/64 |
| **Q**<sup>H</sup> 乘以輸入的 **H** | Golden 的 **R**, 包含左下角的 0, 不限制在格式的範圍內 | 1 LSB | 0.25 LSB | 1/64 |
| `QHY` 的 `out_y` | `in_qh` 乘以 `in_y` | 1 LSB | 0.5 LSB | 1/64 |

**Q**<sup>H</sup> 不直接與 golden 比較。**H** 的 column 接近平行時, 內部的微小誤差會使 **Q** 有很大的差異, 但是 **Q**<sup>H</sup> 乘以 **H** 仍然等於 **R**, 不影響後續的結果。因此檢查的是 **Q**<sup>H</sup> 乘以 **H** 的值。

誤差全部達到上限時, 輸入 `MIMO_DET` 的雜訊增加 0.047 dB。

## 4.7 Sample Waveform

`QRD` 的輸入和輸出如 Fig. 4-7 所示。斜線代表 unknown, c0 到 c3 是 **H** 的 column, r0 到 r3 是 **R** 的 column, q0 到 q3 是 **Q**<sup>H</sup> 的 column。

<div align="center">

![Fig. 4-7](fig/qrd_wave.svg)

**Fig. 4-7** QRD 的輸入和輸出

</div>

`QHY` 的輸入和輸出如 Fig. 4-8 所示。q0 到 q3 是 **Q**<sup>H</sup> 的 column, v0 和 v1 是第 0 和第 1 筆的 **y**, a0 是第 0 筆的結果。

<div align="center">

![Fig. 4-8](fig/qhy_wave.svg)

**Fig. 4-8** QHY 的輸入和輸出

</div>

## 4.8 Note

待定的項目:

| 項目 | 目前的建議 | 說明 |
|---|---|---|
| `QRD` 的 clock | 800 MHz | 合成後符合, 但是沒有餘裕。Layout 後達不到時, 優先增加 pipeline 的級數 |
| `QRD` 的 latency 上限 | 200 cycles | 目前的設計是 87 cycles, 每次迭代使用一級 register 時是 150 cycles, 其餘為保留的空間 |
| `QHY` 的 latency 上限 | 16 cycles | 目前的設計是 8 cycles。合成後可能需要增加 pipeline 的級數 |
| Subcarrier 244 到 254 | `QRD` 仍然計算 | 這 11 個不放置資料, 省略可以節省約 4% 的時間。兩條 lane 都不處理這 11 個 |

---

[目錄](SPEC.md) | 上一章: [Chapter 3. Channel Estimation](03_che.md) | 下一章: [Chapter 5. MIMO Detector](05_mimo_det.md)
