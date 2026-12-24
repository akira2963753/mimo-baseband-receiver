[目錄](SPEC.md) | 上一章: [Chapter 5. LLR and Deinterleaver](05_llr.md)

# Chapter 6. LDPC Decoder

> 這章目前是雛形, 只定義模組做什麼、I/O 和主要規則, 細節之後再補。

這章說明怎麼用 LLR 更正錯誤, 還原 information bits, 也定義整個 `MIMO_RX` 的輸出。負責的模組是 `LDPC_DEC`。

## 6.1 Preliminary

### LDPC Code

TX 把 324 個 information bits 加上 324 個檢查用的 bit, 組成一個 648 bits 的 **codeword**。這 648 bits 要同時滿足 324 條檢查式, 每一條規定某幾個 bit 裡面, 1 的個數必須是偶數。如果收到的 bit 有錯, 就會有檢查式不成立, 解碼器可以利用這一點找出錯誤。

我們使用 IEEE 802.11n 的 LDPC code, 324 條檢查式分成 **12 個 layer**, 每個 layer 有 27 條。同一個 layer 的檢查式不會用到相同的 bit, 所以 27 條可以同時計算。這裡的 layer 和 detector 的 layer 沒有關係。

### Min-Sum Decoding

解碼是一個重複的過程。每條檢查式用其他 bit 的 LLR, 去推測其中一個 bit 應該是 0 還是 1, 再把結果加回那個 bit 的 LLR。重複幾次之後, 正確的 bit 會越來越確定, 錯的會被修正。

**Normalized Min-Sum** 是這個推測的簡化算法: 絕對值取其他 bit 中最小的, 再乘上 0.75; 正負號是其他 bit 的正負號相乘。這樣只需要比較器和加法器。

## 6.2 Design Description

解碼的方式是 **Layered**, 也就是一次處理一個 layer, 算完馬上更新 LLR, 讓下一個 layer 使用。12 個 layer 都處理完算一次 iteration。如果所有檢查式都成立, 就提早結束, 否則最多做 **8 次**。

結束之後, 前 324 個 bit 的正負號就是 information bits。輸出時會附上 `out_ok`, 表示檢查式是否全部成立。

## 6.3 I/O Specification

| Signal name | Direction | Bit width | Definition |
|---|---|:---:|---|
| `clk` | input | 1 | Clock. |
| `rst_n` | input | 1 | Asynchronous active-low reset. |
| `in_valid` | input | 1 | `in_cw` 和 `in_llr` 有效時為 high. |
| `in_ready` | output | 1 | 可以收資料時為 high. |
| `in_cw` | input | 2 | Codeword 編號, 範圍 [0, 2]. |
| `in_llr` | input | 162 | 27 個 LLR, 每個 6 bits. 位寬 **(待定)**. |
| `out_valid` | output | 1 | 其他 output 有效時為 high. |
| `out_cw` | output | 2 | Codeword 編號, 範圍 [0, 2]. |
| `out_bits` | output | 27 | Information bits, 一個 codeword 分 12 次輸出 **(待定)**. |
| `out_ok` | output | 1 | 這個 codeword 的檢查式全部成立時為 high. |

`LDPC_DEC` 的輸出也是 `MIMO_RX` 的輸出。

## 6.4 Specifications

`LDPC_DEC` 的規則:

1. Module name: `LDPC_DEC`。
2. Reset 是 **asynchronous**、**active-low**。Reset 後 `out_valid` 要是 **0**。
3. 每 **4 µs** 要解完 3 個 codeword, 也就是 375 MHz 下每個 codeword 最多 **500 cycles** **(待定)**。
4. 最多 **8 次** iteration, 檢查式全部成立時提早結束。
5. 輸出的 codeword 順序和輸入相同。
6. 檢查式沒有全部成立時, 還是要輸出 information bits, 但 `out_ok` 為 low。
7. RTL 的輸出要和 Python 定點模型**每個 bit 都相同**。

整個 `MIMO_RX` 的目標, 數值都是 **(待定)**:

| 項目 | 目標 |
|---|---|
| 資料速率 | 194.4 Mbps |
| FER | SNR = 16.5 dB 時不超過 1% |
| Clock | 1.5 GHz (QRD、QHY、MIMO_DET、LLR), 375 MHz (輸入、CHE、LDPC_DEC) |
| 延遲 | 一個資料 symbol 收完之後, 12 µs 內輸出它的 information bits |
| 定點化的損失 | 合計 0.3 dB: CHE 0.05, QRD 0.05, MIMO_DET 和 LLR 0.15, LDPC 0.05 |

在浮點模擬中, 整個系統達到 FER = 1% 需要的 SNR 是 **16.1 dB**, 其中通道估計的誤差佔了 1.0 dB。

## 6.5 Note

還沒決定的項目:

| 項目 | 目前的建議 | 說明 |
|---|---|---|
| Code rate | 1/2 | 之後可能會加入其他 code rate |
| LDPC 硬體 | 重新設計 | 先沿用 802.11n 的 code 和 Layered 的作法, 架構之後再調整 |
| 輸出介面 | 每次 27 bits | 之後決定 |
| 上面的系統目標 | 見 6.4 | 做完定點分析和時間預算後確認 |

---

[目錄](SPEC.md) | 上一章: [Chapter 5. LLR and Deinterleaver](05_llr.md)
