[目錄](SPEC.md) | 上一章: [Chapter 2. Channel Estimation](02_che.md) | 下一章: [Chapter 4. MIMO Detector](04_mimo_det.md)

# Chapter 3. QR Decomposition

這章說明怎麼把 **H** 分解成 **Q** 和 **R**, 讓後面的 Best-First 可以一次只解一個未知數。負責的模組有兩個: `QRD` 算出 **Q** 和 **R**, 每個 frame 算一次; `QHY` 用 **Q** 處理每一個收到的 **y**。

## 3.1 Preliminary

### QR Decomposition

[第 2 章](02_che.md)算出 **H** 之後, **y** = **Hx** + **n** 裡只剩 **x** 不知道。但是 4 個未知數混在一起, 最直接的做法是把所有組合都試一遍。每根天線有 16 種符號, 所以共有 16 x 16 x 16 x 16 = 65536 種組合, 而且每個 subcarrier 都要試一次, 硬體做不到。

如果矩陣的左下角都是 0, 問題就簡單很多。如 Fig. 3-1 右邊所示, 最下面一列只剩 x3 一個未知數, 可以先解出來, 再代入上面一列解 x2, 依序往上。

<div align="center">

![Fig. 3-1](fig/qr_solve.svg)

**Fig. 3-1** 乘上 Q 的共軛轉置之後, 可以從最下面一列開始解

</div>

左下角都是 0 的矩陣叫做**上三角矩陣**。把 **H** 拆成 **Q** 和上三角矩陣 **R** 相乘, 就叫做 **QR decomposition (QRD)**:

```math
\mathbf{H} = \mathbf{Q}\mathbf{R}, \qquad \mathbf{Q}^{H}\mathbf{Q} = \mathbf{I}
```

把 **y** 乘上 **Q** 的共軛轉置, **Q** 就會消掉, 只剩下 **R**:

```math
\tilde{\mathbf{y}} = \mathbf{Q}^{H}\mathbf{y} = \mathbf{R}\mathbf{x} + \mathbf{Q}^{H}\mathbf{n}
```

後面把第 i 列稱為 **layer i**。解的順序是 layer 3、2、1、0。

### A Small Example

用[第 1 章](01_input.md#mimo)的 2x2 例子走一次。通道和收到的 **y** 是:

```math
\mathbf{H} = \begin{bmatrix} 3 & 1 \\ 4 & 2 \end{bmatrix}, \qquad \mathbf{y} = \begin{bmatrix} 2 \\ 2 \end{bmatrix}
```

**(1) 分解**: 第一個 column 是 (3, 4), 長度是 5。把它轉到水平, 就會變成 (5, 0)。這個旋轉寫成矩陣就是 **Q**<sup>H</sup>, 同樣的旋轉也套用到第二個 column:

```math
\mathbf{Q}^{H} = \begin{bmatrix} 0.6 & 0.8 \\ -0.8 & 0.6 \end{bmatrix}, \qquad \mathbf{R} = \mathbf{Q}^{H}\mathbf{H} = \begin{bmatrix} 5 & 2.2 \\ 0 & 0.4 \end{bmatrix}
```

左下角變成 0 了。例如右上角的 2.2 是 0.6 x 1 + 0.8 x 2。

**(2) 轉 y**: **y** 也要做同樣的旋轉, 得到 (0.6 x 2 + 0.8 x 2, -0.8 x 2 + 0.6 x 2) = (2.8, -0.4)。

**(3) 從最下面開始解**: 下面一列只有 x1, 所以 x1 = -0.4 / 0.4 = **-1**。代入上面一列, 5 x0 + 2.2 x (-1) = 2.8, 所以 x0 = **1**。和第 1 章送出的 (1, -1) 相同。

這三步就對應到硬體: (1) 是 `QRD`, (2) 是 `QHY`, (3) 是 `MIMO_DET`。(1) 只和 **H** 有關, 所以每個 frame 做一次。(2) 和 (3) 每個 **y** 都要做。

### Why Not the Inverse Matrix

直接乘上 **H** 的反矩陣也能解出 **x**, 但是雜訊會一起被放大。上面的例子裡:

```math
\mathbf{H}^{-1} = \begin{bmatrix} 1 & -0.5 \\ -2 & 1.5 \end{bmatrix}
```

雜訊乘上它之後, 能量要乘上每一列的平方和: 第一列是 1 + 0.25 = 1.25 倍, 第二列是 4 + 2.25 = **6.25 倍**。x1 的雜訊變大這麼多, 很容易判斷錯誤。通道的條件越差, 放大越嚴重。

**Q**<sup>H</sup> 只是旋轉, 不會改變長度 (每一列的平方和都是 0.36 + 0.64 = 1), 所以雜訊不會變大。

但是一層一層解也有自己的問題: 如果下面的 x1 解錯了, 錯的值代入上面一列, x0 也會跟著錯。所以[第 4 章](04_mimo_det.md)不會只相信第一次的答案, 會多試幾種可能。

## 3.2 Design Description

### Algorithm

QRD 從左到右, 一次處理一個 column, 共 4 個 round。如 Fig. 3-2 所示, round i 用旋轉把 column i 在對角線以下的值變成 0, 對角線變成正實數。同樣的旋轉也要套用到右邊的其他 column。

- 藍色框是這個 round 處理的 column。
- 灰色的 x 還會改變, 橘色已經是 **R** 的最後結果。Round i 做完, **R** 的第 i 列就決定了。

<div align="center">

![Fig. 3-2](fig/qrd_steps.svg)

**Fig. 3-2** 4 個 round 把 H 變成 R

</div>

**Q** 不用另外計算。在 **H** 的右邊放一個單位矩陣 **I**, 一起做同樣的旋轉。**H** 變成 **R** 的時候, **I** 就變成 **Q** 的共軛轉置, 剛好是 `QHY` 需要的。原因是, 所有的旋轉合起來就是乘上 **Q**<sup>H</sup>, 而 **Q**<sup>H</sup> 乘上 **I** 還是 **Q**<sup>H</sup>。用上面的例子看:

```math
\left[ \begin{array}{cc|cc} 3 & 1 & 1 & 0 \\ 4 & 2 & 0 & 1 \end{array} \right] \ \rightarrow \ \left[ \begin{array}{cc|cc} 5 & 2.2 & 0.6 & 0.8 \\ 0 & 0.4 & -0.8 & 0.6 \end{array} \right]
```

### CORDIC

旋轉的意思是把兩個值 (a, b) 當成平面上的一個箭頭, 轉到水平方向, 第二個值就會變成 0。

一般的旋轉要先算出 cos 和 sin, 再做 4 次乘法, 而且 cos 和 sin 還要用到除法和開根號, 硬體很大。**CORDIC** 避開了這些。它把一個角度拆成很多個固定的小角度, 一次轉一個。第 i 次轉的角度是 arctan(2<sup>-i</sup>), 也就是 45、26.6、14.0、7.1 度這樣一直變小。選這些角度, 是因為轉的時候只要乘上 2<sup>-i</sup>, 在硬體裡就是右移 i 個 bit:

```math
x' = x + d \cdot 2^{-i} y, \qquad y' = y - d \cdot 2^{-i} x
```

d 是方向, +1 是順時針, -1 是逆時針。要把箭頭轉到水平, 每次只要看 y 的正負號: y 是正的就順時針轉, 是負的就逆時針轉。以 (3, 4) 為例, 答案應該是長度 5、角度 53.13 度:

| i | 角度 | 方向 | 轉完的 x | 轉完的 y | 目前總共轉了 |
|:---:|:---:|:---:|:---:|:---:|:---:|
| 0 | 45.00 | 順 | 7.000 | 1.000 | 45.00 |
| 1 | 26.57 | 順 | 7.500 | -2.500 | 71.57 |
| 2 | 14.04 | 逆 | 8.125 | -0.625 | 57.53 |
| 3 | 7.13 | 逆 | 8.203 | 0.391 | 50.40 |
| 4 | 3.58 | 順 | 8.228 | -0.122 | 53.98 |
| 5 | 1.79 | 逆 | 8.231 | 0.135 | 52.19 |
| ... | | | | | |
| 13 | 0.01 | | 8.234 | -0.001 | 53.13 |

y 越來越接近 0, 角度越來越接近 53.13 度。但是 x 是 8.234, 不是 5, 因為上面的式子省略了 cos, 每轉一次長度都會變長一點。14 次之後固定是 **1.647 倍**, 不管轉的方向是什麼都一樣, 所以最後乘上常數 0.607 就能補回來: 8.234 x 0.607 = 5.00。

CORDIC 有兩種模式, 如 Fig. 3-3 所示:

- **Vectoring**: 把 (a, b) 轉到水平, 並記住轉了多少角度。
- **Rotation**: 用記住的角度去轉另外一組值 (c, d)。

硬體其實不用算出角度是幾度, 只要記住每一次的方向 (順或逆), 共 14 bits, 再加 1 bit 記住有沒有先轉 180 度 (見下面的 CORDIC PE)。Rotation 時照同樣的方向再轉一次, 角度就會完全相同。

<div align="center">

![Fig. 3-3](fig/cordic.svg)

**Fig. 3-3** CORDIC 的兩種模式

</div>

**H** 的值是複數, 所以要分兩步才能把一個值變成 0:

1. **Make real**: 把一個複數的實部和虛部當成 (a, b), 轉成正實數。同一列的其他值也轉同樣的角度。
2. **Make zero**: 把上下兩列的實數當成 (a, b), 轉完之後下面那個變成 0。這兩列的其他值也轉同樣的角度, 先轉實部, 再轉虛部。

例如同一個 column 的兩個值是 3+4j 和 5+12j。Make real 把它們轉成 5 和 13, make zero 再把 (5, 13) 轉成 (13.93, 0)。

每個 round 都要先把這個 round 的每一列 make real, 再把對角線那一列依序和下面的每一列 make zero。一個矩陣需要的角度數量是:

| Round | Make real | Make zero |
|:---:|:---:|:---:|
| 0 | 4 | 3 |
| 1 | 3 | 2 |
| 2 | 2 | 1 |
| 3 | 1 | 0 |
| **合計** | **10** | **6** |

> **Note**: Make zero 的實部和虛部一定要用**同一個角度**。各用各的角度也能讓 **H** 的下面變成 0, 但是 y 的實部是 Re(**H**)Re(**x**) - Im(**H**)Im(**x**), 兩部分已經相減成一個數字, 沒辦法分開轉, **y** 就會和 **R** 對不上。

### Word Length

位寬會影響 QR memory 的大小, 也會影響 detector 看到的雜訊。把正確的 **x** 代入 [3.1](#qr-decomposition) 的 ỹ = **Rx** + **Q**<sup>H</sup>**n**, 兩邊的差就是雜訊加上捨入的誤差:

```math
\text{noise} = \text{average of } \left| \tilde{\mathbf{y}} - \mathbf{R}\mathbf{x} \right|^2
```

這個值增加多少 dB, 需要的 SNR 就增加多少 dB, 所以用它來比較位寬。作法和[第 2 章](02_che.md#word-length)相同: 整數 bits 固定, 一次只捨入一個訊號, SNR 是 16 dB。上限訂為 0.05 dB, 輸入的 **H** 用已經選定的 S2.6。結果如 Fig. 3-4 所示。

<div align="center">

![Fig. 3-4](fig/qrd_width.svg)

**Fig. 3-4** QRD 和 QHY 的位寬和雜訊

</div>

| 訊號 | 選定的格式 | Bits | 雜訊增加 |
|---|:---:|:---:|:---:|
| `QHY` 的輸入 **y** | S3.5 | 9 | 0.005 dB |
| `QRD` 的輸出 **R** | S2.6 | 9 | 0.003 dB |
| `QRD` 的輸出 **Q**<sup>H</sup> | S0.8 | 9 | 0.001 dB |
| `QHY` 的輸出 **Q**<sup>H</sup>**y** | S3.6 | 10 | 0.001 dB |
| 四個一起 | | | **0.011 dB** |

四個一起只用掉 0.011 dB, 其餘留給 CORDIC 和乘法的誤差, 也就是 3.4 的誤差上限。`QRD` 要做很多次旋轉, 誤差會一直累積, 所以要留比較大的空間。

`QRD` 內部用 **S5.15**, 共 21 bits, CORDIC 做 **14 次**迭代:

- **整數 5 bits**: **H** 的一個 column 有 4 個複數, 實部和虛部最大都是 4, 所以長度最大是 11.3。旋轉不會改變長度, 只有 CORDIC 還沒乘 0.607 之前會變成 1.647 倍, 也就是 18.6, 小於 32。
- **小數 15 bits**: 右移時多出來的 bits 直接捨去, 每次迭代都會少一點。用程式試算 76 萬個矩陣, 14 個小數 bits 有 1 個矩陣的誤差超過上限, 15 個就全部符合。

### Hardware Architecture

Fig. 3-5 是 `QRD` 的硬體架構。它是一個 **systolic array**: 很多個相同的小單元排在一起, 資料從一個單元傳到下一個, 每個單元只做自己的那一步。它像工廠的生產線, 一個矩陣還沒有全部做完, 下一個矩陣就可以從頭開始, 而且每個單元只和隔壁相連, 接線短, clock 可以比較快。這裡的單元是 **CORDIC PE**, 共 16 個, 剛好對應上面的 10 個 make real 和 6 個 make zero。

<div align="center">

![Fig. 3-5](fig/qrd_block.svg)

**Fig. 3-5** QRD 的硬體架構

</div>

- **橘色**是 make real, **紫色**是 make zero。兩種都是同一個 CORDIC PE, 只是送進去的兩個值不同。
- 一列對應一條直線, Row 0 到 Row 3 從上面進來。Make zero 把上面那列送到右邊, 去和下一列 make zero; 把下面那列往下送, 進到下一個 round。
- **粉紅色**的 Delay 讓資料等一個 PE 的 latency, 這樣上下兩列才會同時到達 make zero。
- **藍色**是輸入的 4 列, **綠色**是輸出的 4 列。輸出前會捨入成 9 bits, 先算完的列要等最後一列, 讓 4 列在同一個 cycle 輸出, 這部分圖上沒有畫。

**資料怎麼走**: **H** 一次送一個 column, 後面接著 **I** 的 4 個 column, 所以一個矩陣有 8 個 column。Round i 的角度由 column i 決定: column i 經過時, PE 用 vectoring 找出角度並記住, 後面的 column 都用 rotation 轉同樣的角度。更前面的 column 已經是 0, 怎麼轉都還是 0。

例如一個 PE 屬於 round 1, 8 個 column 依序經過它: column 0 在它負責的列已經是 0, 轉了也沒有影響; column 1 到的時候用 vectoring, 記住方向; column 2、3 和後面 **I** 的 4 個 column 都用記住的方向轉。下一個矩陣的 column 1 到的時候, 再換成新的方向。

**一個 column 2 cycles**: Make zero 要先轉實部, 再轉虛部, 所以每 2 cycles 才能送一個 column。一個矩陣是 8 x 2 = **16 cycles**, 而且不用等前一個矩陣算完, 下一個就可以進來。

**Clock**: `QRD` 用 **800 MHz**, 是 400 MHz 的 2 倍, 所以 `QRD` 的 2 cycles 剛好是 400 MHz 的 1 cycle。H memory 和 QR memory 都用 400 MHz, 每個 cycle 讀或寫一格, 跟得上 `QRD`。這兩個 clock 由同一個來源產生, 邊緣要對齊, 中間就不需要 FIFO。

**CORDIC PE**: 第 1 級把指向左邊的箭頭先轉 180 度, 因為 CORDIC 的迭代最多只能轉 99 度左右。接著是 14 次迭代, 每 2 次放一級 register, 共 7 級。最後一級乘 0.607。所以一個 PE 的 latency 是 1 + 7 + 1 = **9 cycles**。

**Latency**: Row 3 要走的路最長, 是 9 個 PE latency, 另外還有 6 級 register (輸入、輸出, 和 4 次把實部和虛部合起來)。從第一個 column 輸入到第一個 column 輸出是:

```math
9 \times 9 + 6 = 87\ \text{cycles}
```

合成之後如果達不到 800 MHz, 可以每次迭代都放一級 register, 一個 PE 變成 16 cycles, 整個是 150 cycles。如果最慢的是乘 0.607 那一級, 就把乘法再切成兩級。兩種做法都不影響速度, 還是每 16 cycles 一個矩陣。

**時間**: 算完 255 個矩陣, 從第一個輸入到最後一個輸出需要:

```math
254 \times 16 + 87 + 14 = 4165\ \text{cycles}
```

最後的 14 是同一個矩陣第一個到最後一個 column 的間隔。在 800 MHz 下是 5.2 µs, 比一個 symbol 的 4 µs 長, 但是每個 frame 只要算一次。重點是每個 **y**(k) 到的時候, 同一個 k 的 **Q** 要算好。所以最後一個 pilot symbol 的 **H**(k) 一寫進 H memory, 就開始算這個 k, 一邊寫一邊讀。

如果 **y** 是平均送進來的, 每 4 µs / 256 = 15.6 ns 有一個 k, 而 `QRD` 算一個矩陣要 16 cycles = 20 ns, 所以會慢慢落後, 到最後一個 k 時約落後 1.1 µs。但是資料的 **y**(k) 比最後一個 pilot 的 **y**(k) 晚 4 µs, 所以第一個資料 symbol 需要的 **Q**, 還是至少提早約 2.7 µs 算好。就算最後一個 pilot 的 **y** 晚到、第一個資料 symbol 的 **y** 又用最快的速度送來, 也還有約 1.2 µs。

**y memory**: 因為 **Q** 一定先算好, **y** 不用等 **Q**。需要 y memory 是因為 `MIMO_DET` 前面的 FIFO 滿的時候, `QHY` 會停下來, 還沒處理的 **y** 要有地方放。用時間模型測試, 每 5 cycles 送一筆時, 16 dB 最多只有 1 筆, 15 dB 最多 6 筆。所以容量用 **16 筆**。

**QR memory**: `QRD` 的輸出存進 QR memory, 給後面 16 個資料 symbol 重複使用。固定是 0 的位置不用存, 所以每個 subcarrier 是 432 bits:

| 內容 | 大小 |
|---|---|
| **R** | 對角線 4 個實數 + 右上角 6 個複數 = 16 個值 x 9 bits = 144 bits |
| **Q** 的共軛轉置 | 16 個複數 x 18 bits = 288 bits |

總容量是:

```math
255\ \text{subcarriers} \times 432\ \text{bits} = 110160\ \text{bits}
```

讀 **Q**<sup>H</sup> 的是 `QHY`, 讀 **R** 的是 `MIMO_DET`, 所以分成兩塊 memory。兩條 lane 各自要讀, 所以每條 lane 各有一組, 存自己的 128 個 subcarrier。都用 400 MHz:

| Memory | 大小 | 一格存什麼 |
|---|---|---|
| **Q**<sup>H</sup> | 每條 lane 512 x 72 bits | 一個 column, 一個 subcarrier 用 4 格 |
| **R** | 每條 lane 512 x 36 bits | 四分之一個 **R**, 一個 subcarrier 用 4 格 |

一個 cycle 只能讀一格或寫一格的 single-port SRAM 就夠用, 寫入優先, 剩下的 cycle 給後面讀。以 400 MHz 計算:

- **寫入**: `QRD` 每 8 cycles 算完一個矩陣, 輪流給兩條 lane, 其中 4 cycles 寫 **R**, 4 cycles 寫 **Q**<sup>H</sup>。所以 `QRD` 在算的時候, 每塊 memory 只有 25% 的 cycles 在寫。
- **讀取**: 一筆 **y** 要讀 4 格, 平均每 13.1 cycles 一筆, 約佔 30%。

`QRD` 輸出的一個 column 只維持 1 cycle, 是 400 MHz 的半個 cycle, 所以要先用一組 register 多留 1 cycle, memory 才一定收得到。

**R** 的 4 個 column 分別有 9、27、45 和 63 bits, 但是 R memory 的一格是 36 bits, 所以寫入前要重新排成 4 格:

| 格 | 內容 | 什麼時候寫 |
|:---:|---|---|
| 0 | r00、r01、r11 | 收到 column 1 |
| 1 | r02、r12 | 收到 column 2 |
| 2 | r03、r13 | 收到 column 3 |
| 3 | r22、r23、r33 | 下一個 cycle, 這時 `QRD` 已經開始輸出 **Q**<sup>H</sup> |

放不進去的值先存在一個 36 bits 的 register, 等到它的那一格再寫。讀的時候依序讀 4 格, 湊成完整的 **R** 再交給 `MIMO_DET`。

**QHY**: 一個 **y** 要做 4x4 的矩陣乘向量, 也就是 16 次複數乘法。在 1.6 GHz 下, 一條 lane 平均每 52 cycles 才需要處理一個 **y**, 所以用 **1 個複數乘法器** (4 個實數乘法器) 輪流算。做法是一次處理 **Q**<sup>H</sup> 的一個 column:

```math
\tilde{\mathbf{y}} = \mathbf{q}_0 y_0 + \mathbf{q}_1 y_1 + \mathbf{q}_2 y_2 + \mathbf{q}_3 y_3
```

**q**<sub>j</sub> 是 **Q**<sup>H</sup> 的 column j, y<sub>j</sub> 是 RX 天線 j 收到的值。每個 cycle 算一個 row, 所以一個 column 是 **4 cycles**, 剛好是 QR memory 在 400 MHz 的 1 個 cycle。4 個 column 都加起來就是答案, 一筆最快 **16 cycles**。

中間的乘法和加法都保留全部的 bits, 只有輸出時才捨入成 S3.6, 超出範圍就限制在最大或最小值。從最後一個 column 輸入到輸出是 **8 cycles**。

### Input

`QRD` 每收到一個 `in_valid`, 就得到 **H**(k) 的一個 column, 格式和 `CHE` 的輸出相同。一個矩陣要送 4 次, 順序是 column 0 到 3。後面的單位矩陣由 `QRD` 自己產生, 不用送。

`QHY` 每收到一個 `in_valid`, 就得到 **Q** 的共軛轉置的一個 column, 用 `in_col` 表示是第幾個, 還有同一個 subcarrier 的 **y**(k)。一筆 **y** 要送 4 次, 順序是 column 0 到 3。

### Output

`QRD` 也是一次輸出一個 column, 用 `out_col` 表示是第幾個: 0 到 3 是 **R** 的 column 0 到 3, 4 到 7 是 **Q** 的共軛轉置的 column 0 到 3。

`QHY` 輸出乘完的結果, 和 **R** 一起交給 Best-First。

## 3.3 I/O Specification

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
| `out_re [0:3]` | output | 9 x 4 | 這個 column 的實部, index 是 row。**R** 是 S2.6, **Q**(k) 的共軛轉置是 S0.8. |
| `out_im [0:3]` | output | 9 x 4 | 同上, 虛部. |

`QHY`:

| Signal name | Direction | Bit width | Definition |
|---|---|:---:|---|
| `clk` | input | 1 | 1.6 GHz clock. |
| `rst_n` | input | 1 | Asynchronous active-low reset. |
| `in_valid` | input | 1 | 其他 input 有效時為 high. |
| `in_col` | input | 2 | **Q**(k) 的共軛轉置的 column 編號, 範圍 [0, 3]. |
| `in_k` | input | 7 | Lane 裡的 subcarrier 編號, 範圍 [0, 121]. |
| `in_y_re [0:3]` | input | 9 x 4 | **y**(k) 的實部, index 是 RX 天線, S3.5. |
| `in_y_im [0:3]` | input | 9 x 4 | 同上, 虛部. |
| `in_qh_re [0:3]` | input | 9 x 4 | 這個 column 的實部, index 是 row, S0.8. |
| `in_qh_im [0:3]` | input | 9 x 4 | 同上, 虛部. |
| `out_valid` | output | 1 | `out_k` 和 `out_y` 有效時為 high. |
| `out_k` | output | 7 | Lane 裡的 subcarrier 編號, 範圍 [0, 121]. |
| `out_y_re [0:3]` | output | 10 x 4 | **Q**(k) 的共軛轉置乘上 **y**(k) 的實部, index 是 layer, S3.6. |
| `out_y_im [0:3]` | output | 10 x 4 | 同上, 虛部. |

## 3.4 Specifications

1. Module name: `QRD` 和 `QHY`。
2. Reset 是 **asynchronous**、**active-low**。Reset 後所有輸出都要是 **0**。
3. `in_valid` 為 low 時, 其他 input 是 **unknown**, 不能使用。
4. `out_valid` 為 low 時, 其他 output 都要是 **0**。
5. `QRD` 每個 frame 收到 **255 個**矩陣, `in_k` 依序從 0 到 254。一個矩陣的 4 個 column 依序輸入, `in_k` 相同。
6. `QRD` 同一個矩陣相鄰的兩個 column 剛好間隔 **2 cycles**。相鄰兩個矩陣的第一個 column 至少間隔 **16 cycles**。
7. `QRD` 每個矩陣輸出 **8 個** column, `out_col` 依序從 0 到 7, 相鄰的兩個剛好間隔 **2 cycles**。矩陣的順序和輸入相同。
8. `QRD` 從一個矩陣的第一個 column 輸入, 到第一個 column 輸出, 最多 **200 cycles** **(待定)**。
9. **R** 的左下角和對角線的虛部要剛好是 **0**, 對角線的實部不能是負的。
10. `QHY` 每筆 **y** 的 4 個 column 依序輸入, 4 次的 `in_k` 和 `in_y` 都相同。相鄰的兩個 `in_valid` 至少間隔 **4 cycles**, 換到下一筆時也一樣。
11. `QHY` 每收到 4 個 column, 對應一個 `out_valid`, 順序和輸入相同。從 column 3 輸入到輸出, 最多 **16 cycles** **(待定)**。
12. 誤差的上限如下表, 算法見 [1.2 的 Allowed Error](01_input.md#allowed-error)。**R** 和 **Q**<sup>H</sup> 是 `QRD` 的輸出。

| 檢查的值 | 和什麼比 | 最大誤差 | 平均誤差 | 1 LSB |
|---|---|:---:|:---:|:---:|
| **R** 的對角線和右上角 | Golden 的 **R** | 1 LSB | 0.5 LSB | 1/64 |
| **Q**<sup>H</sup> 乘上輸入的 **H** | Golden 的 **R**, 包含左下角的 0, 不用限制在範圍內 | 1 LSB | 0.25 LSB | 1/64 |
| `QHY` 的 `out_y` | `in_qh` 乘上 `in_y` | 1 LSB | 0.5 LSB | 1/64 |

**Q**<sup>H</sup> 不直接和 golden 比。**H** 的 column 很接近平行時, 內部一點點誤差就會讓 **Q** 差很多, 但是乘回 **H** 還是正確的 **R**, 不影響後面的結果, 所以檢查的是乘回去之後的值。

就算誤差全部用到上限, 送進 `MIMO_DET` 的雜訊也只增加 0.047 dB。

## 3.5 Sample Waveform

`QRD` 的輸入和輸出如 Fig. 3-6 所示。斜線代表 unknown, c0 到 c3 是 **H** 的 column, r0 到 r3 是 **R** 的 column, q0 到 q3 是 **Q** 的共軛轉置的 column。

<div align="center">

![Fig. 3-6](fig/qrd_wave.svg)

**Fig. 3-6** QRD 的輸入和輸出

</div>

`QHY` 的輸入和輸出如 Fig. 3-7 所示。q0 到 q3 是 **Q** 的共軛轉置的 column, v0 和 v1 是第 0 和第 1 筆的 **y**, a0 是第 0 筆的結果。

<div align="center">

![Fig. 3-7](fig/qhy_wave.svg)

**Fig. 3-7** QHY 的輸入和輸出

</div>

## 3.6 Note

還沒決定的項目:

| 項目 | 目前的建議 | 說明 |
|---|---|---|
| `QRD` 的 clock | 800 MHz | 還沒有合成。達不到時先多切幾級 pipeline |
| `QRD` 的 latency 上限 | 200 cycles | 現在的設計是 87 cycles。每次迭代都放一級 register 是 150 cycles, 先留空間 |
| `QHY` 的 latency 上限 | 16 cycles | 現在的設計是 8 cycles。合成後可能要多切幾級 pipeline, 先留空間 |
| Subcarrier 244 到 254 | `QRD` 照樣計算 | 這 11 個不放資料, 跳過可以省約 4% 的時間。兩條 lane 都不處理這 11 個 |

---

[目錄](SPEC.md) | 上一章: [Chapter 2. Channel Estimation](02_che.md) | 下一章: [Chapter 4. MIMO Detector](04_mimo_det.md)
