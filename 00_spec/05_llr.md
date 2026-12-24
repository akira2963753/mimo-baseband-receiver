[目錄](SPEC.md) | 上一章: [Chapter 4. MIMO Detector](04_mimo_det.md) | 下一章: [Chapter 6. LDPC Decoder](06_ldpc.md)

# Chapter 5. LLR and Deinterleaver

> 這章目前是雛形, 只定義模組做什麼、I/O 和主要規則, 細節之後再補。

這章說明怎麼把 detector 的結果變成 LDPC decoder 需要的輸入。負責的模組有兩個: `LLR` 算出每個 bit 有多可信, `DEINTER` 把 bit 換回 codeword 原本的順序。

## 5.1 Preliminary

### LLR

Detector 找到的 4 個符號各帶 4 bits, 可以直接轉成 16 個 0 或 1。但是有些 bit 很確定, 有些只是勉強猜的, LDPC decoder 如果知道這個差別, 就能更正更多錯誤。

**LLR** (Log-Likelihood Ratio) 就是用來表示可信程度的數值。正負號代表這個 bit 是 0 或 1, 絕對值越大代表越確定。算法是比較兩個距離:

```math
LLR(b) = \frac{d_1 - d_0}{\sigma^2}
```

d0 是這個 bit 為 0 的所有答案中最小的距離, d1 是這個 bit 為 1 的最小距離, σ² 是雜訊的能量。LLR 大於等於 0 時, 這個 bit 判斷為 0。

### Interleaving

如果某個 subcarrier 的通道很差, 上面的 16 個 bit 會一起變得不可靠。LDPC 比較擅長更正分散的錯誤, 所以 TX 會先把 codeword 的 bit 順序打散再送出, 這個動作叫做 **interleaving**。RX 要把順序換回來, 叫做 **deinterleaving**。

## 5.2 Design Description

### LLR Calculation

Detector 只給一組最佳答案, 所以每個 bit 只知道 d0 和 d1 其中一個, 另一個要另外找。方法是把這個 bit 翻過來, 重新找一組答案:

1. 比這個 bit 所在的 layer 先解的 layer, 符號不變。
2. 這個 bit 所在的 layer, 選翻過來之後最近的符號。
3. 後面的 layer 依序選最近的符號。

一筆資料有 16 個 bit, 所以會多出 16 組答案。每個 bit 的 d0 和 d1, 從這 16 組和最佳答案裡面選最小的。

這樣找到的距離不一定是真正的最小值, 會讓 LLR 偏大, 所以最後要把 LLR 限制在 **±6** 以內。

### Deinterleaving

一個資料 symbol 有 3 個 codeword, 共 1944 bits。第 i 個 bit (i = 0 到 1943) 放在位置 p:

```math
p = (1201 \times i) \bmod 1944
```

位置 p 對應到 subcarrier p / 16 (取整數)、TX 天線 (p mod 16) / 4 (取整數)、該符號的第 (p mod 4) 個 bit, 第 0 個是 MSB。`DEINTER` 先把一個 symbol 的 LLR 存進 memory, 再照 i 的順序讀出來。

## 5.3 I/O Specification

`LLR`:

| Signal name | Direction | Bit width | Definition |
|---|---|:---:|---|
| `clk` | input | 1 | Clock. |
| `rst_n` | input | 1 | Asynchronous active-low reset. |
| `in_valid` | input | 1 | 其他 input 有效時為 high. |
| `in_k` | input | 7 | Subcarrier 編號. |
| `in_x [0:3]` | input | 4 x 4 | `MIMO_DET` 的最佳答案. |
| `in_ped` | input | 7 | 最佳答案的距離, U1.6. |
| `in_y`, `in_r` | input | 和 `MIMO_DET` 相同 | 同一個 subcarrier 的 `QHY` 輸出和 **R**. |
| `in_inv_n0` **(待定)** | input | **(待定)** | 1/σ². |
| `out_valid` | output | 1 | `out_k` 和 `out_llr` 有效時為 high. |
| `out_k` | output | 7 | Subcarrier 編號. |
| `out_llr` | output | 96 | 16 個 LLR, 每個 6 bits, signed. 位寬 **(待定)**. |

`DEINTER`:

| Signal name | Direction | Bit width | Definition |
|---|---|:---:|---|
| `clk` | input | 1 | Clock. |
| `rst_n` | input | 1 | Asynchronous active-low reset. |
| `in_valid` | input | 1 | `in_k` 和 `in_llr` 有效時為 high. |
| `in_k` | input | 7 | Subcarrier 編號. |
| `in_llr` | input | 96 | `LLR` 的輸出. |
| `out_valid` | output | 1 | 其他 output 有效時為 high. |
| `out_ready` | input | 1 | LDPC decoder 可以收資料時為 high. |
| `out_cw` | output | 2 | Codeword 編號, 範圍 [0, 2]. |
| `out_llr` | output | 162 | 27 個 LLR, 每個 6 bits, 依照 codeword 的順序 **(待定)**. |

## 5.4 Specifications

1. Module name: `LLR` 和 `DEINTER`。
2. Reset 是 **asynchronous**、**active-low**。Reset 後 `out_valid` 要是 **0**。
3. `LLR` 每收到一筆輸入, 就輸出同一個 subcarrier 的 16 個 LLR。
4. LLR 大於等於 0 代表 bit 0, 絕對值不超過 **6**。
5. `DEINTER` 一個 codeword 分 **24 次**輸出, 每次 27 個 LLR, codeword 依序是 0、1、2 **(待定)**。
6. `DEINTER` 輸出前一個 symbol 的時候, 要能同時寫入下一個 symbol, 不能遺失資料。
7. RTL 的輸出要和 Python 定點模型**每個 bit 都相同**。

## 5.5 Note

還沒決定的項目:

| 項目 | 目前的建議 | 說明 |
|---|---|---|
| `LLR` 的硬體 | 和 `MIMO_DET` 共用 pipeline | 找一組翻過來的答案, 和搜尋的一圈做的事情幾乎相同 |
| σ² 的來源 | 先由外部輸入 | 模擬中假設已經知道, 實際的 RX 要自己估計 |
| LLR 位寬 | 6 bits | 做定點分析時決定 |
| Clock | `LLR` 用 1.5 GHz, `DEINTER` 讀出端用 375 MHz | 做時間預算時決定 |

---

[目錄](SPEC.md) | 上一章: [Chapter 4. MIMO Detector](04_mimo_det.md) | 下一章: [Chapter 6. LDPC Decoder](06_ldpc.md)
