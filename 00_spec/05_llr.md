[目錄](SPEC.md) | 上一章: [Chapter 4. MIMO Detector](04_mimo_det.md) | 下一章: [Chapter 6. LDPC Decoder](06_ldpc.md)

# Chapter 5. LLR and Deinterleaver

這章說明怎麼把 detector 的結果變成 LDPC decoder 需要的輸入。負責的模組有兩個: `LLR` 算出每個 bit 有多可信, `DEINTER` 把 bit 換回 codeword 原本的順序。

## 5.1 Preliminary

### LLR

Detector 找到的 4 個符號各帶 4 bits, 可以直接轉成 16 個 0 或 1。但是有些 bit 很確定, 有些只是勉強猜的, LDPC decoder 如果知道這個差別, 就能更正更多錯誤。

**LLR** (Log-Likelihood Ratio) 就是用來表示可信程度的數值。正負號代表這個 bit 是 0 或 1, 絕對值越大代表越確定。算法是比較兩個距離:

```math
LLR(b) = \frac{d_1 - d_0}{\sigma^2}
```

d0 是這個 bit 為 0 的所有答案中最小的距離, d1 是這個 bit 為 1 的最小距離, σ² 是雜訊的能量。LLR 大於等於 0 時, 這個 bit 判斷為 0。

**公式怎麼來的**: LLR 原本的定義是兩個機率相除再取自然對數, 名稱裡的 Log、Likelihood、Ratio 就是這個意思:

```math
LLR(b) = \ln \frac{P(b = 0)}{P(b = 1)}
```

1. 雜訊越大越少見。距離是 d 的答案, 機率和 exp(-d / σ²) 成正比。距離越大, 機率越小。
2. b = 0 的機率, 是所有 b = 0 的答案的機率加起來。但是 exp 下降得很快, 總和幾乎由距離最小的那一個決定, 所以只留下它。這個近似叫做 **max-log**。
3. 代進去, 對數和指數抵消, 就剩下 (d1 - d0) / σ²。

所以 LLR 可以換算成判斷正確的機率:

| LLR 的絕對值 | 判斷正確的機率 |
|:---:|:---:|
| 0 | 50%, 完全用猜的 |
| 1 | 73% |
| 2 | 88% |
| 4 | 98.2% |
| 7.5 (我們的最大值) | 99.94% |

除以 σ² 的意義是, 同樣的距離差, 在雜訊小的時候比較可信。例如距離差 0.4, σ² = 0.1 時 LLR 是 4, 很確定; σ² = 0.4 時 LLR 只有 1, 沒什麼把握。

**例子**: 接續[第 4 章的例子](04_mimo_det.md#second-distance), σ² = 1, 最佳答案的距離是 0.37, x1 的 bit 是 0 和 1, 兩個對面的距離都是 1.97。所以第 0 個 bit 的 LLR 是 (1.97 - 0.37) / 1 = **+1.6**, 第 1 個 bit 是 **-1.6**。

### Interleaving

如果某個 subcarrier 的通道很差, 上面的 16 個 bit 會一起變得不可靠。LDPC 比較擅長更正分散的錯誤, 所以 TX 會先把 codeword 的 bit 順序打散再送出, 這個動作叫做 **interleaving**。RX 要把順序換回來, 叫做 **deinterleaving**。

[第 2 章](02_che.md#interpolation-and-smoothing)說過相鄰 subcarrier 的通道很接近, 所以通道差的時候, 通常是**連續好幾個** subcarrier 一起差。Fig. 5-1 假設 subcarrier 20 到 32 的通道很差, 看 codeword 0 受到多少影響。

<div align="center">

![Fig. 5-1](fig/interleave.svg)

**Fig. 5-1** Codeword 0 的位置, 每 27 個 bit 畫一條藍線

</div>

- **不打散**: codeword 0 的 648 bits 全部擠在 subcarrier 0 到 40。有 208 個 bit 在通道差的地方, 佔 32%, 很可能解不出來。
- **打散**: 648 bits 平均分布在 122 個 subcarrier, 只有 70 個 bit 受影響, 佔 11%。其他兩個 codeword 也各分擔一部分, 三個都有機會解出來。

總共壞掉的 bit 一樣多, 只是由 3 個 codeword 平分, 而且每個 codeword 裡壞的 bit 也不會連在一起。

## 5.2 Design Description

### LLR Calculation

`MIMO_DET` 已經給了需要的兩個距離: 最佳答案的距離 `in_ped`, 和每個 bit 對面的距離 `in_other` (見 [4.2 的 Second Distance](04_mimo_det.md#second-distance))。最佳答案的 bit 是 0 時, d0 是 `in_ped`, d1 是 `in_other`; bit 是 1 時相反。所以上面的公式可以寫成:

```math
LLR(b) = \pm \frac{d_{other} - d_{best}}{\sigma^2}
```

最佳答案的 bit 是 0 時取正號, 是 1 時取負號。對面的距離不會比最佳答案的小, 所以相減的結果不會是負的。

硬體對 16 個 bit 各做三步:

1. `in_other` 減掉 `in_ped`。
2. 乘上 1/σ²。除法不好做, 所以輸入的是倒數。
3. 捨入, 超過 **7.5** 時輸出 7.5, 再加上正負號。

沒有遇過相反答案的 bit, `in_other` 是最大值 127, 一樣照這三步算, 不用特別處理。

例如 `in_ped` = 6, `in_other` = 32, `in_inv_n0` = 10, 最佳答案的 bit 是 1:

1. 32 - 6 = 26, 也就是距離差 26 / 64 = 0.41。
2. 26 x 10 = 260。
3. (260 + 16) >> 5 = 8, 也就是 8 x 0.5 = 4.0。真正的值是 0.41 x 10 = 4.06, 誤差只有 0.1 LSB。Bit 是 1, 所以輸出 **-4.0**。

### Quality of LLR

改變位寬之後, 要知道 LLR 變差多少。這裡用的是 LLR 帶的**資訊量**: LLR 每次都說對而且很確定時是 1, 完全沒有幫助時是 0, 說錯而且很確定時會扣很多。

```math
I = 1 - \mathrm{mean}\left( \log_2\left( 1 + e^{-a\,x\,LLR} \right) \right)
```

x 在送出的 bit 是 0 時為 +1, 是 1 時為 -1。a 是所有 LLR 共用的倍數, 選讓 I 最大的那個, 因為全部的 LLR 一起放大或縮小, 不影響 Min-Sum 的解碼結果。

SNR = 16 dB 時, I 約為 0.73, SNR 每增加 1 dB, I 增加 0.0488。所以 I 減少多少, 除以 0.0488 就是需要的 SNR 增加多少 dB。同一批資料可以直接比較, 需要的資料比用 FER 少很多。計算的程式是 `02_fxp/information.py`。

### Word Length

`LLR` 要決定的是輸入 1/σ² 和輸出 LLR 的格式。SNR = 16 dB 的結果如 Fig. 5-2 所示, 上限訂為 0.05 dB。

<div align="center">

![Fig. 5-2](fig/llr_width.svg)

**Fig. 5-2** LLR 的位寬

</div>

| 訊號 | 選定的格式 | Bits | 需要的 SNR 增加 |
|---|:---:|:---:|:---:|
| 輸入 1/σ² | U5.0 | 5 | +0.012 dB |
| 輸出 LLR | S3.1 | 5 | -0.002 dB |

- **1/σ²**: 圖中是最差的捨入, 也就是剛好差半個間隔。範圍到 31, 對應 SNR = 20.9 dB, 更高的 SNR 也用 31。
- **LLR 的間隔** (中圖): 1/2 就夠了, 再細沒有好處。用 1 時, 接上 LDPC 的 FER 會多需要約 0.05 dB。
- **LLR 的範圍** (右圖): ±8 剛好。太小時分不出很確定和普通確定的 bit。太大時也會變差, 因為有些 bit 只是沒找到相反的答案, 其實沒那麼確定, 限制在 ±8 可以減少這些 bit 的影響。

### Architecture of LLR

`LLR` 的硬體架構如 Fig. 5-3 所示。16 個 bit 各有一條相同的 **lane**, 圖中的虛線框是其中一條, 所以每個 cycle 都可以收一筆。

<div align="center">

![Fig. 5-3](fig/llr_block.svg)

**Fig. 5-3** LLR 的硬體架構

</div>

1. **Subtract**: `in_other` 減掉 `in_ped`。同時把 `in_x` 的符號編號轉成 [Gray code](04_mimo_det.md#output), 取出這條 lane 負責的 bit。
2. **Multiply**: 乘上 1/σ²。
3. **Round, Limit and Sign**: 距離的 1 LSB 是 1/64, LLR 的 1 LSB 是 1/2, 差 32 倍, 所以加 16 再右移 5 bits, 就是四捨五入。超過 15 就用 15, 也就是 7.5。最後依照 bit 是 0 或 1 決定正負號。

Latency 是 **3 cycles**。

乘法器有 16 個, 但是每個只有 7 x 5 bits, 非常小。只用 4 個乘法器輪流算也來得及, 但是 `MIMO_DET` 最多會在連續 4 個 cycle 各輸出一筆, 前面就要多一個 FIFO, 每筆 142 bits。粗估省下的面積會被 FIFO 抵銷, 所以選比較簡單的作法。

### Deinterleaving

每條 lane 有自己的 `LLR` 和 `DEINTER`。一個資料 symbol 裡, 一條 lane 有 3 個 codeword, 共 1944 bits。第 i 個 bit (i = 0 到 1943) 放在位置 p:

```math
p = (1201 \times i) \bmod 1944
```

位置 p 對應到 lane 裡的 subcarrier p / 16 (取整數)、TX 天線 (p mod 16) / 4 (取整數)、該符號的第 (p mod 4) 個 bit, 第 0 個是 MSB。`DEINTER` 先把一個 symbol 的 LLR 存進 memory, 再照 i 的順序讀出來。

Codeword 0 的前 8 個 bit 會放在下面的位置, 相鄰的 bit 至少隔 46 個 subcarrier:

| i | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 |
|---|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|
| 位置 p | 0 | 1201 | 458 | 1659 | 916 | 173 | 1374 | 631 |
| Subcarrier | 0 | 75 | 28 | 103 | 57 | 10 | 85 | 39 |

**為什麼選 1201**, 有三個原因:

- **不會重複**: 1201 和 1944 沒有共同的因數, 所以 1944 個 i 剛好對應到 1944 個不同的 p, 每個位置用一次。如果選 1200, 兩者都能被 24 整除, 很多 bit 會放到同一個位置。
- **分得很平均**: 1201 / 1944 = 0.618, 接近黃金比例。用黃金比例當間隔時, 不管取前面幾個, 點都會分散得很平均, 不會擠在一起。
- **硬體簡單**: i 增加 1, p 就增加 1201, 超過 1944 再減掉 1944。只要加法器, 不用存一張 1944 格的對照表。

### Architecture of DEINTER

`LDPC_DEC` 一次要拿 27 個 LLR, 但是它們在 symbol 裡的位置是打散的。如果全部放在 register 裡, 2 個 symbol 要 19440 bits。Fig. 5-4 的作法是把 LLR 放在一塊 SRAM, 只有正在整理的那個 codeword 放在 register。

<div align="center">

![Fig. 5-4](fig/deinter_block.svg)

**Fig. 5-4** DEINTER 的硬體架構

</div>

1. **Change Clock**: `LLR` 用 1.6 GHz, 後面都用 400 MHz, 中間用一個 FIFO 隔開。最多會用到 5 筆, 所以深度是 8。
2. **Store in Arrival Order**: 照收到的順序寫進 512 x 45 bits 的 single-port SRAM, 一格放 8 個 LLR (40 bits)。一個 symbol 用 243 格, SRAM 可以放兩個 symbol。讀和寫同時發生時先寫, 因為前面停不下來。
3. **Pick One Codeword**: 把整個 symbol 讀一遍, 只有屬於這個 codeword 的 LLR 才寫進 **Collector**。3 個 codeword 讀 3 遍。
4. **Send 27 LLRs**: Collector 收齊之後, 每個 cycle 送出 27 個。

**放在 Collector 的哪裡**: Collector 有 27 個 bank, 每個 bank 有 24 個 LLR。位置 p 的 LLR 放在 bank (p mod 27)。1944 是 27 的倍數, 所以每次輸出的 27 個 LLR 剛好在 27 個不同的 bank, 而且從 bank 到輸出的接線固定不變。

在 bank 裡的第幾個, 要從 p 算回 i。因為 (1201 x 1753) mod 1944 = 1, 所以:

```math
i = (1753 \times p) \bmod 1944, \qquad column = \lfloor i / 27 \rfloor
```

column 是 0 到 71: 除以 24 的商是 codeword 編號, 餘數是在 bank 裡的第幾個。硬體不用做這個乘法: p 增加 27 時, column 剛好增加 25 (mod 72), 所以用加法就能算出來。

例如位置 p = 28, 是 subcarrier 1 的 TX 天線 3 的第 0 個 bit:

1. 28 mod 27 = 1, 放在 **bank 1**。
2. i = (1753 x 28) mod 1944 = 484。
3. 484 / 27 = 17 餘 25, 所以 column 是 17。17 / 24 = 0 餘 17, 屬於 **codeword 0**, 放在 bank 1 的**第 17 個**。
4. 輸出第 17 次時, bank 1 的值接到 `out_llr[25]` (上面的餘數 25)。

再看同一個 bank 的 p = 1: i = 1753, 1753 / 27 = 64 餘 25, 也是接到 `out_llr[25]`。同一個 bank 永遠接到同一個輸出, 這就是「接線固定不變」的意思。它的 column 64 除以 24 是 2 餘 16, 所以屬於 codeword 2。

**時間**: 一個 symbol 要寫 243 次、讀 3 x 243 = 729 次, 共 972 cycles, 是 4 µs (1600 cycles) 的 61%。用 200 個 frame 模擬, `LDPC_DEC` 每個 codeword 都用滿 525 cycles 時, 舊的 symbol 讀完之後, 最少還有 213 cycles 才會被新的 symbol 蓋掉。frame 結束後, 最久 5.1 µs 解完最後一個 codeword。

## 5.3 I/O Specification

`LLR`:

| Signal name | Direction | Bit width | Definition |
|---|---|:---:|---|
| `clk` | input | 1 | 1.6 GHz clock. |
| `rst_n` | input | 1 | Asynchronous active-low reset. |
| `in_valid` | input | 1 | 其他 input 有效時為 high. |
| `in_k` | input | 7 | Lane 裡的 subcarrier 編號, 範圍 [0, 121]. |
| `in_x [0:3]` | input | 4 x 4 | `MIMO_DET` 的最佳答案. |
| `in_ped` | input | 7 | 最佳答案的距離, U1.6. |
| `in_other [0:3][0:3]` | input | 7 x 16 | 16 個對面的距離, U1.6. Index 和 `MIMO_DET` 相同. |
| `in_inv_n0` | input | 5 | 1/σ², U5.0. 同一個 frame 內不變. |
| `out_valid` | output | 1 | `out_k` 和 `out_llr` 有效時為 high. |
| `out_k` | output | 7 | Lane 裡的 subcarrier 編號, 範圍 [0, 121]. |
| `out_llr [0:3][0:3]` | output | 5 x 16 | 16 個 LLR, S3.1. Index 和 `in_other` 相同. |

`DEINTER`:

| Signal name | Direction | Bit width | Definition |
|---|---|:---:|---|
| `clk_fast` | input | 1 | 1.6 GHz clock, 給 `in_valid`、`in_k`、`in_llr` 使用. |
| `clk` | input | 1 | 400 MHz clock, 給其他訊號使用. |
| `rst_n` | input | 1 | Asynchronous active-low reset. |
| `in_valid` | input | 1 | `in_k` 和 `in_llr` 有效時為 high. |
| `in_k` | input | 7 | Lane 裡的 subcarrier 編號, 範圍 [0, 121]. |
| `in_llr [0:3][0:3]` | input | 5 x 16 | `LLR` 的輸出. |
| `out_valid` | output | 1 | 其他 output 有效時為 high. |
| `out_ready` | input | 1 | LDPC decoder 可以收資料時為 high. |
| `out_cw` | output | 2 | Codeword 編號, 範圍 [0, 2]. |
| `out_llr [0:26]` | output | 5 x 27 | 27 個 LLR, S3.1, 依照 codeword 的順序. |

## 5.4 Specifications

1. Module name: `LLR` 和 `DEINTER`。
2. Reset 是 **asynchronous**、**active-low**。Reset 後所有輸出都要是 **0**。
3. `LLR` 每收到一筆輸入, 就輸出同一個 subcarrier 的 16 個 LLR, 順序和輸入相同, latency 最多 **8 cycles** **(待定)**。輸入可能連續每個 cycle 都有一筆。
4. LLR 大於等於 0 代表 bit 0, 絕對值不超過 **7.5**。
5. `DEINTER` 一個 codeword 分 **24 次**輸出, 每次 27 個 LLR, codeword 依序是 0、1、2。`out_valid` 和 `out_ready` 都是 high 時才算送出一次。`out_valid` 是 high 而 `out_ready` 是 low 時, 所有輸出都要保持不變。
6. `DEINTER` 輸出前一個 symbol 的時候, 要能同時寫入下一個 symbol。只要 `LDPC_DEC` 每個 codeword 不超過 **525 cycles** (包含接收的 24 cycles), 就不能遺失資料。
7. `LLR` 的誤差: 最大 **1 LSB**, 平均最多 **0.5 LSB** (1 LSB = 1/2)。就算全部用到上限, 需要的 SNR 也只增加 0.04 dB。
8. `DEINTER` 只改變順序, LLR 的值不能改變。
9. 兩個模組的 `out_valid` 為 low 時, 其他 output 都要是 **0**。

## 5.5 Sample Waveform

`LLR` 的輸入和輸出如 Fig. 5-5 所示。v0 到 v2 是 3 筆輸入, a0 到 a2 是對應的結果。

<div align="center">

![Fig. 5-5](fig/llr_wave.svg)

**Fig. 5-5** LLR 的輸入和輸出

</div>

`DEINTER` 輸出一個 codeword 如 Fig. 5-6 所示。c0 到 c23 是 24 次輸出, 每次 27 個 LLR。c2 遇到 `out_ready` 是 low, 所以多停一個 cycle。

<div align="center">

![Fig. 5-6](fig/deinter_wave.svg)

**Fig. 5-6** DEINTER 的輸出

</div>

## 5.6 Note

還沒決定的項目:

| 項目 | 目前的建議 | 說明 |
|---|---|---|
| `LLR` 的 latency 上限 | 8 cycles | 現在的設計是 3 cycles。合成後可能要多切幾級 pipeline, 先留空間 |
| σ² 的來源 | 先由外部輸入 `in_margin` (2σ²) 和 `in_inv_n0` (1/σ²) | 模擬中假設已經知道, 實際的 RX 要自己估計。1/σ² 少 10% 時, 需要的 SNR 增加 0.014 dB, 少 20% 時增加 0.04 dB |
| Clock | 1.6 GHz 和 400 MHz | 還沒有合成。兩個 clock 由同一個來源產生, 但是 FIFO 不需要它們對齊 |

---

[目錄](SPEC.md) | 上一章: [Chapter 4. MIMO Detector](04_mimo_det.md) | 下一章: [Chapter 6. LDPC Decoder](06_ldpc.md)
