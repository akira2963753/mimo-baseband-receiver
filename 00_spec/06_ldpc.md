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

**Normalized Min-Sum** 是這個推測的簡化算法: 絕對值取其他 bit 中最小的, 再乘上 0.875; 正負號是其他 bit 的正負號相乘。這樣只需要比較器和加法器。

## 6.2 Design Description

### Layered Decoding

解碼的方式是 **Layered**, 也就是一次處理一個 layer, 算完馬上更新 LLR, 讓下一個 layer 使用。12 個 layer 都處理完算一次 iteration。如果所有檢查式都成立, 就提早結束, 否則最多做 **8 次**。另一種作法是全部檢查式都算完再一起更新, 要 16 次才有一樣的效果。

硬體要記住兩種值:

- **總和**: 每個 bit 目前的 LLR, 共 648 個, 開始時是輸入的 LLR。
- **訊息**: 每條檢查式上次給每個 bit 的推測, 共 2376 個, 開始時是 0。

處理一條檢查式時, 對它用到的 7 或 8 個 bit 做這三步:

1. 總和減掉這條檢查式上次給的訊息, 得到其他來源的 LLR。
2. 找出絕對值最小和第二小的, 乘 0.875, 再加上正負號, 就是新的訊息。最小的那個 bit 用第二小的值, 其他 bit 用最小的值。
3. 新的訊息加回第 1 步的結果, 就是新的總和。

結束之後, 前 324 個總和的正負號就是 information bits, 大於等於 0 是 bit 0。輸出時會附上 `out_ok`, 表示檢查式是否全部成立。

### Word Length

輸入的 LLR 在[第 5 章](05_llr.md#word-length)已經決定是 S3.1, 輸出只有 0 和 1, 所以要決定的都在內部。圖中看的是 FER, 和浮點的 decoder 用同一批 LLR 比較, 再換算成需要的 SNR 增加多少, 上限訂為 0.05 dB。SNR 用 15.5 dB, 因為 16 dB 時錯誤太少, 要跑很多資料。結果如 Fig. 6-1 所示。

<div align="center">

![Fig. 6-1](fig/ldpc_width.svg)

**Fig. 6-1** LDPC_DEC 內部的位寬

</div>

| 訊號 | 選定的格式 | Bits | 說明 |
|---|:---:|:---:|---|
| 訊息 | S4.1 | 6 | 範圍是 ±15.5。少 1 個 bit 時, 需要的 SNR 會多 0.5 dB |
| 總和 | S6.1 | 8 | 範圍是 ±63.5。少 1 個 bit 時, 需要的 SNR 會多 0.09 dB |

- **間隔** (右圖): 訊息和總和都用 1/2, 和輸入相同。用 1 會多 0.22 dB, 用更細的 1/4 沒有好處。
- **超出範圍**: 訊息和總和都限制在最大值, 不能 overflow 變號。
- **乘 0.875**: 不需要乘法器, 用 8 倍減掉 1 倍, 再切掉最低的 3 個 bit。這裡要直接切掉, 不要四捨五入。四捨五入時, 2 以下的訊息乘完還是原本的值, 等於沒有乘, 需要的 SNR 會多約 0.15 dB。

照這樣選, 需要的 SNR 沒有增加, 反而比浮點少一點 (不同的測試資料是 0.03 到 0.08 dB), 因為切掉小數讓小的訊息更保守, 對這個 code 剛好有幫助。

位寬是**建議值**, 不是規則。RTL 可以用別的位寬, 只要符合 6.4 的規則 7。照這個作法寫成的整數模型是 `02_fxp/fxp_models/ldpc_fxp.py`, 寫 RTL 時可以拿來逐步比對。

### Memory

總和需要 648 x 8 = 5184 bits。訊息全部存下來要 2376 x 6 = 14256 bits, 但是同一條檢查式的訊息只有兩種絕對值, 所以每條只要存 21 bits: 最小和第二小的絕對值 (各 5 bits)、最小的是第幾個 (3 bits)、8 個正負號。324 條共 6804 bits, 不到一半。

## 6.3 I/O Specification

| Signal name | Direction | Bit width | Definition |
|---|---|:---:|---|
| `clk` | input | 1 | Clock. |
| `rst_n` | input | 1 | Asynchronous active-low reset. |
| `in_valid` | input | 1 | `in_cw` 和 `in_llr` 有效時為 high. |
| `in_ready` | output | 1 | 可以收資料時為 high. |
| `in_cw` | input | 2 | Codeword 編號, 範圍 [0, 2]. |
| `in_llr [0:26]` | input | 5 x 27 | 27 個 LLR, S3.1. |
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
7. 誤差用 FER 檢查: SNR = 15.5 dB, 至少 30000 個 codeword, RTL 解錯的數量最多是 golden 的 **1.14 倍**, 相當於需要的 SNR 多 **0.05 dB**。Golden 是浮點的 decoder, 兩者用同一批 LLR。
8. `out_ok` 為 high 時, 輸出的 codeword 一定要符合全部的檢查式。

整個 `MIMO_RX` 的目標, 數值都是 **(待定)**:

| 項目 | 目標 |
|---|---|
| 資料速率 | 194.4 Mbps |
| FER | SNR = 16.5 dB 時不超過 1% |
| Clock | 1.5 GHz (QRD、QHY、MIMO_DET、LLR), 375 MHz (輸入、CHE、LDPC_DEC) |
| 延遲 | 一個資料 symbol 收完之後, 12 µs 內輸出它的 information bits |
| 定點化的損失 | 合計 0.3 dB: CHE 0.05, QRD 0.05, MIMO_DET 和 LLR 0.15, LDPC 0.05 |

在浮點模擬中, 整個系統達到 FER = 1% 需要的 SNR 是 **15.3 dB**, 其中通道估計的誤差佔了約 1 dB。把 `CHE` 到 `LLR` 的輸入和輸出都捨入成選定的格式, `LDPC_DEC` 換成上面的整數模型, 結果同樣是 **15.3 dB**, 所以定點化的損失預算還沒有用到, 留給 RTL 的誤差。

## 6.5 Note

還沒決定的項目:

| 項目 | 目前的建議 | 說明 |
|---|---|---|
| Code rate | 1/2 | 之後可能會加入其他 code rate |
| LDPC 硬體 | 重新設計 | 先沿用 802.11n 的 code 和 Layered 的作法, 架構之後再調整 |
| 輸出介面 | 每次 27 bits | 之後決定 |
| 每個 layer 的時間 | 5 個 cycle 以內 | 最差是 8 次 x 12 個 layer = 96 個 layer, 要在 500 cycles 內做完 |
| 上面的系統目標 | 見 6.4 | 做完時間預算後確認 |

---

[目錄](SPEC.md) | 上一章: [Chapter 5. LLR and Deinterleaver](05_llr.md)
