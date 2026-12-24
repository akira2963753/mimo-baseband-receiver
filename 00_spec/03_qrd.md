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

> **Note**: 直接乘上 **H** 的反矩陣也能解出 **x**, 但是雜訊會一起被放大。**Q** 的作用只是旋轉, 不會改變長度, 所以雜訊不會變大。

## 3.2 Design Description

### Algorithm

QRD 從左到右, 一次處理一個 column, 共 4 個 round。如 Fig. 3-2 所示, round i 用旋轉把 column i 在對角線以下的值變成 0, 對角線變成正實數。同樣的旋轉也要套用到右邊的其他 column。

- 藍色框是這個 round 處理的 column。
- 灰色的 x 還會改變, 橘色已經是 **R** 的最後結果。Round i 做完, **R** 的第 i 列就決定了。

<div align="center">

![Fig. 3-2](fig/qrd_steps.svg)

**Fig. 3-2** 4 個 round 把 H 變成 R

</div>

**Q** 不用另外計算。在 **H** 的右邊放一個單位矩陣 **I**, 一起做同樣的旋轉。**H** 變成 **R** 的時候, **I** 就變成 **Q** 的共軛轉置, 剛好是 `QHY` 需要的。

### CORDIC

旋轉的意思是把兩個值 (a, b) 當成平面上的一個箭頭, 轉到水平方向, 第二個值就會變成 0。

**CORDIC** 是用硬體計算旋轉的方法。它把一個角度拆成很多個固定的小角度, 一次轉一個, 每次只需要移位和加法。轉完之後長度會變成 1.647 倍, 所以最後要乘上常數 0.607 補回來。CORDIC 有兩種模式, 如 Fig. 3-3 所示:

- **Vectoring**: 把 (a, b) 轉到水平, 並記住轉了多少角度。
- **Rotation**: 用記住的角度去轉另外一組值 (c, d)。

<div align="center">

![Fig. 3-3](fig/cordic.svg)

**Fig. 3-3** CORDIC 的兩種模式

</div>

**H** 的值是複數, 所以要分兩步才能把一個值變成 0:

1. 把一個複數的實部和虛部當成 (a, b), 轉成正實數。同一列的其他值也轉同樣的角度。
2. 把上下兩列的實數當成 (a, b), 轉完之後下面那個變成 0。這兩列的其他值也轉同樣的角度, 實部和虛部分開轉。

一個矩陣總共需要 **128 次** CORDIC 運算 (已經知道是 0 的位置不用轉, 沒有算進去):

| Round | Vectoring | Rotation | 合計 |
|---|:---:|:---:|:---:|
| 0 | 7 | 52 | 59 |
| 1 | 5 | 37 | 42 |
| 2 | 3 | 19 | 22 |
| 3 | 1 | 4 | 5 |
| **合計** | **16** | **112** | **128** |

### Word Length

位寬會影響 QR memory 的大小, 也會影響 detector 看到的雜訊。把正確的 **x** 代入 3.1 最後的式子, 兩邊的差就是雜訊加上捨入的誤差:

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

四個一起只用掉 0.011 dB, 其餘留給 CORDIC 和乘法的誤差, 也就是 3.4 的規則 9。`QRD` 要做很多次旋轉, 誤差會一直累積, 所以要留比較大的空間。

### Hardware Architecture

Fig. 3-5 是硬體架構。`QRD` 從 H memory 讀出一個 **H**(k), 和 **I** 一起放進 registers, 重複 4 個 round, 再把結果寫進 QR memory。

<div align="center">

![Fig. 3-5](fig/qrd_block.svg)

**Fig. 3-5** QRD 和 QHY

</div>

**時間**: 最後一個 pilot symbol 結束後, 資料 symbol 會馬上進來。我們給 `QRD` 一個 symbol 的時間, 也就是 4 µs, 算完 127 個矩陣。在 1.5 GHz 下是 6000 cycles, 分配如下 **(待定)**:

```math
126 \times 45 + 300 = 5970\ \text{cycles} \le 6000\ \text{cycles}
```

意思是每 45 cycles 開始算一個新的矩陣, 每個矩陣最多 300 cycles 算完。

**4 個 PE 共用**: 一個矩陣要 128 次運算, 每個 PE 每個 cycle 可以開始一次。45 cycles 內 4 個 PE 可以做 180 次, 使用率是 71%, 所以 4 個就夠了。它們不綁定固定的位置, 而是一起輪流處理所有的運算。

**排程**: 處理的順序和資料無關, 每個矩陣都用同一張固定的時間表, 控制電路只需要一個計數器。下表是用程式排出來的結果, 都在 300 cycles 以內。

| 一個 PE 的 latency | 一個矩陣的 latency | 同時處理的矩陣 |
|:---:|:---:|:---:|
| 10 cycles | 126 cycles | 3 個 |
| 15 cycles | 183 cycles | 5 個 |
| 20 cycles | 256 cycles | 6 個 |
| 25 cycles | 260 cycles | 6 個 |

**Registers**: 一個矩陣還沒算完, 後面的就已經開始了, 所以 registers 最多要同時存 300 / 45, 約 **7 個**矩陣。

**y memory**: `QRD` 還在計算時, 第一個資料 symbol 就會進來, 所以 **y** 要先存起來, 等 **Q** 算好再處理。容量做時間預算時決定 **(待定)**。

**QR memory**: 每個 subcarrier 要存 432 bits:

| 內容 | 大小 |
|---|---|
| **R** | 對角線 4 個實數 + 右上角 6 個複數 = 16 個值 x 9 bits = 144 bits |
| **Q** 的共軛轉置 | 16 個複數 x 18 bits = 288 bits |

總容量是:

```math
127\ \text{subcarriers} \times 432\ \text{bits} = 54864\ \text{bits}
```

**QHY**: 一個 **y** 要做 4x4 的矩陣乘向量, 也就是 16 次複數乘法。每 45 cycles 才需要處理一個 **y**, 所以一個複數乘法器就夠了 **(待定)**。

### Input

`QRD` 每收到一個 `in_valid`, 就得到一個完整的 **H**(k)。`QHY` 每收到一個 `in_valid`, 就得到同一個 subcarrier 的 **y**(k) 和 **Q** 的共軛轉置。

### Output

`QRD` 輸出 **R** 和 **Q** 的共軛轉置。`QHY` 輸出乘完的結果, 和 **R** 一起交給 Best-First。

## 3.3 I/O Specification

4x4 矩陣的 port 有兩個 index, 第一個是 row, 第二個是 column。例如 `in_h_re [1][2]` 是 h12 的實部。

`QRD`:

| Signal name | Direction | Bit width | Definition |
|---|---|:---:|---|
| `clk` | input | 1 | Clock. |
| `rst_n` | input | 1 | Asynchronous active-low reset. |
| `in_valid` | input | 1 | `in_k` 和 `in_h` 有效時為 high. |
| `in_k` | input | 7 | Subcarrier 編號, 範圍 [0, 126]. |
| `in_h_re [0:3][0:3]` | input | 9 x 16 | **H**(k) 的實部, S2.6. |
| `in_h_im [0:3][0:3]` | input | 9 x 16 | **H**(k) 的虛部, S2.6. |
| `out_valid` | output | 1 | 其他 output 有效時為 high. |
| `out_k` | output | 7 | Subcarrier 編號, 範圍 [0, 126]. |
| `out_r_diag [0:3]` | output | 9 x 4 | **R**(k) 的對角線 r00, r11, r22, r33, 都是實數, S2.6. |
| `out_r_re [0:5]` | output | 9 x 6 | **R**(k) 的右上角, 依序是 r01, r02, r03, r12, r13, r23 的實部, S2.6. |
| `out_r_im [0:5]` | output | 9 x 6 | 同上, 虛部. |
| `out_qh_re [0:3][0:3]` | output | 9 x 16 | **Q**(k) 的共軛轉置的實部, S0.8. |
| `out_qh_im [0:3][0:3]` | output | 9 x 16 | 同上, 虛部. |

`QHY`:

| Signal name | Direction | Bit width | Definition |
|---|---|:---:|---|
| `clk` | input | 1 | Clock. |
| `rst_n` | input | 1 | Asynchronous active-low reset. |
| `in_valid` | input | 1 | `in_k`、`in_y`、`in_qh` 有效時為 high. |
| `in_k` | input | 7 | Subcarrier 編號, 範圍 [0, 126]. |
| `in_y_re [0:3]` | input | 9 x 4 | **y**(k) 的實部, S3.5. |
| `in_y_im [0:3]` | input | 9 x 4 | **y**(k) 的虛部, S3.5. |
| `in_qh_re [0:3][0:3]` | input | 9 x 16 | **Q**(k) 的共軛轉置的實部, S0.8. |
| `in_qh_im [0:3][0:3]` | input | 9 x 16 | 同上, 虛部. |
| `out_valid` | output | 1 | `out_k` 和 `out_y` 有效時為 high. |
| `out_k` | output | 7 | Subcarrier 編號, 範圍 [0, 126]. |
| `out_y_re [0:3]` | output | 10 x 4 | **Q**(k) 的共軛轉置乘上 **y**(k) 的實部, index 是 layer, S3.6. |
| `out_y_im [0:3]` | output | 10 x 4 | 同上, 虛部. |

## 3.4 Specifications

1. Module name: `QRD` 和 `QHY`。
2. Reset 是 **asynchronous**、**active-low**。Reset 後所有輸出都要是 **0**。
3. `in_valid` 為 low 時, 其他 input 是 **unknown**, 不能使用。
4. `out_valid` 為 low 時, 其他 output 都要是 **0**。
5. `QRD` 每個 frame 收到 **127 個**矩陣, `in_k` 依序從 0 到 126。
6. 兩個模組相鄰的兩個 `in_valid` 至少間隔 **45 cycles** **(待定)**。
7. 每個 `in_valid` 對應一個 `out_valid`, 順序相同。`QRD` 的 latency 最多 **300 cycles**, `QHY` 最多 **30 cycles** **(待定)**。
8. `out_r_diag` 的 4 個值不能是負的。
9. 誤差的上限如下表, 算法見 [1.2 的 Allowed Error](01_input.md#allowed-error)。

| 檢查的值 | 和什麼比 | 最大誤差 | 平均誤差 | 1 LSB |
|---|---|:---:|:---:|:---:|
| `out_r` | **R** | 1 LSB | 0.5 LSB | 1/64 |
| `out_qh` 乘上 `in_h` | **R**, 包含左下角的 0, 不用限制在範圍內 | 1 LSB | 0.25 LSB | 1/64 |
| `out_y` | `in_qh` 乘上 `in_y` | 1 LSB | 0.5 LSB | 1/64 |

`out_qh` 不直接和 golden 比。**H** 的 column 很接近平行時, 內部一點點誤差就會讓 **Q** 差很多, 但是乘回 **H** 還是正確的 **R**, 不影響後面的結果, 所以檢查的是乘回去之後的值。

就算誤差全部用到上限, 送進 `MIMO_DET` 的雜訊也只增加 0.047 dB。

## 3.5 Sample Waveform

`QRD` 的輸入和輸出如 Fig. 3-6 所示。斜線代表 unknown。`QHY` 的規則相同, 只有 latency 不同。

<div align="center">

![Fig. 3-6](fig/qrd_wave.svg)

**Fig. 3-6** QRD 的輸入和輸出

</div>

## 3.6 Note

還沒決定的項目:

| 項目 | 目前的建議 | 說明 |
|---|---|---|
| Clock | 1.5 GHz | H memory 的寫入端是 375 MHz, 讀出端是 1.5 GHz |
| 間隔和 latency | 45 和 300 cycles | 要在 4 µs 內算完 127 個矩陣 |
| CORDIC PE 的 latency | 最多 25 cycles | 超過的話, 一個矩陣可能無法在 300 cycles 內算完 |
| CORDIC 的迭代次數 | 14 次 | 次數越多越準, 但是越慢。用程式試算 76 萬個矩陣, 內部用 14 個小數 bits、14 次迭代, 全部符合容許誤差 |
| Subcarrier 122 到 126 | `QRD` 照樣計算 | 這 5 個只放補 0 的 bit, 跳過可以省約 4% 的時間。`MIMO_DET` 不處理這 5 個 |

現有的 QRD (Final-EVD) 可以拿來改, 需要調整的地方:

| 項目 | 現有的 QRD | 這個系統需要的 |
|---|---|---|
| 矩陣 | 3x3 實數 | 4x4 複數, 多一步把複數轉成實數 |
| 架構 | 3x3 的 systolic array, 由 3 個 CORDIC PE 和 delay unit 組成, 每個 PE 處理固定的位置 | 目前是 4 個 PE 共用。順序固定, 所以也可以改用 systolic array **(待定)** |
| CORDIC PE | 有 vectoring 和 rotation 兩種模式 | 可以沿用, pipeline 要切得更細才能到 1.5 GHz |

---

[目錄](SPEC.md) | 上一章: [Chapter 2. Channel Estimation](02_che.md) | 下一章: [Chapter 4. MIMO Detector](04_mimo_det.md)
