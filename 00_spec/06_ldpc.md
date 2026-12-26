[目錄](SPEC.md) | 上一章: [Chapter 5. LLR and Deinterleaver](05_llr.md) | 下一章: [Chapter 7. System Integration](07_integration.md)

# Chapter 6. LDPC Decoder

這章說明怎麼用 LLR 更正錯誤, 還原 information bits, 也定義整個 `MIMO_RX` 的輸出。負責的模組是 `LDPC_DEC`。

## 6.1 Preliminary

### LDPC Code

TX 把 324 個 information bits 加上 324 個檢查用的 bit, 組成一個 648 bits 的 **codeword**。這 648 bits 要同時滿足 324 條檢查式, 每一條規定某幾個 bit 裡面, 1 的個數必須是偶數。如果收到的 bit 有錯, 就會有檢查式不成立, 解碼器可以利用這一點找出錯誤。

例如有一條檢查式用到 4 個 bit, TX 送出 1、0、1、0, 有兩個 1, 是偶數, 所以成立。如果第二個 bit 收成 1, 變成三個 1, 就不成立, RX 知道這 4 個 bit 裡面有錯。只有一條檢查式時不知道是哪一個錯, 但是每個 bit 會出現在好幾條檢查式裡, 互相對照就能找出來。

LDPC 是 Low-Density Parity-Check 的縮寫。Parity check 就是上面的檢查式, low density 是指每條檢查式只用到很少的 bit: 648 個之中只用 7 或 8 個。用得少, 計算量才小。

我們使用 IEEE 802.11n 的 LDPC code, 如 Fig. 6-1 所示。648 個 bit 分成 24 個 **column**, 每個 column 有 27 bits。324 條檢查式分成 **12 個 layer**, 每個 layer 有 27 條。這裡的 layer 和 detector 的 layer 沒有關係。

<div align="center">

![Fig. 6-1](fig/ldpc_matrix.svg)

**Fig. 6-1** 檢查式和 bit 的關係, 一列是一個 layer

</div>

有顏色的格子代表這個 layer 用到這個 column, 數字是**轉動量**。轉動量是 s 時, 這個 layer 的第 r 條檢查式用到這個 column 的第 (r + s) mod 27 個 bit。

以 layer 1 為例, 它用到 column 0、1、4、6、7、8、13、14, 所以每條檢查式有 8 個 bit。第 0 條檢查式在 column 0 用到第 22 個 bit (轉動量 22), 在 column 4 用到第 17 個。第 5 條檢查式在 column 0 用到第 (5 + 22) mod 27 = 0 個 bit。

這種排法對硬體很有利:

- **27 條可以同時算**: 同一個 layer 的 27 條檢查式, 在每個 column 裡用到的 bit 都不同, 不會互相搶。
- **接線簡單**: 27 條檢查式和 27 個 bit 的對應只是一個轉動, 用一組 rotate 電路就夠, 不用每個 bit 都有自己的接線。
- **表格很小**: 整個 code 只要記住 88 個格子的位置和轉動量。

### Min-Sum Decoding

解碼是一個重複的過程。每條檢查式用其他 bit 的 LLR, 去推測其中一個 bit 應該是 0 還是 1, 再把結果加回那個 bit 的 LLR。重複幾次之後, 正確的 bit 會越來越確定, 錯的會被修正。

**Normalized Min-Sum** 是這個推測的簡化算法: 絕對值取其他 bit 中最小的, 再乘上 0.875; 正負號是其他 bit 的正負號相乘。這樣只需要比較器和加法器。

**為什麼是這樣算**:

- **正負號**: 檢查式規定 1 的個數是偶數。其他 bit 如果有奇數個 1, 這個 bit 就必須是 1, 有偶數個 1 時必須是 0。負的 LLR 代表 1, 所以把其他的正負號相乘, 就得到這個 bit 應該有的正負號。
- **絕對值取最小**: 推測要成立, 其他每個 bit 都要是對的, 所以可信程度由最不確定的那一個決定, 就像一條鍊子的強度由最弱的一環決定。
- **乘 0.875**: 只看最小的那一個會稍微高估, 因為其他 bit 也可能出錯。乘上一個小於 1 的數可以補回來。

**例子**: 一條檢查式用到 4 個 bit, TX 送出的都是 0, RX 的 LLR 是 4、-1、2.5、3。第二個是負的, 判斷成 1, 所以收錯了:

| Bit | LLR | 其他 bit 的最小絕對值 | 其他 bit 的正負號相乘 | 推測 | 加總 |
|:---:|:---:|:---:|:---:|:---:|:---:|
| 0 | 4 | 1 | 負 | -0.875 | 3.125 |
| 1 | **-1** | 2.5 | 正 | +2.1875 | **1.1875** |
| 2 | 2.5 | 1 | 負 | -0.875 | 1.625 |
| 3 | 3 | 1 | 負 | -0.875 | 2.125 |

加總之後 4 個都是正的, 錯的 bit 被改對了。其他 3 個變小了一點, 因為這條檢查式懷疑它們, 但是它們本來就比較確定, 所以沒有被改錯。這也說明為什麼需要 LLR: 如果只知道 0 和 1, 就不知道該改哪一個。

表中「其他 bit 的最小絕對值」只有兩種: 最小的那個 bit (bit 1) 看到的是第二小的 2.5, 其他 bit 看到的都是最小的 1。所以硬體只要找出最小和第二小的值, 不用每個 bit 各找一次。

## 6.2 Design Description

### Layered Decoding

解碼的方式是 **Layered**, 也就是一次處理一個 layer, 算完馬上更新 LLR, 讓下一個 layer 使用。12 個 layer 都處理完算一次 iteration。如果所有檢查式都成立, 就提早結束, 否則最多做 **12 次**。另一種作法叫做 **flooding**, 全部檢查式都用舊的 LLR 算完再一起更新, 大約要兩倍的次數才有一樣的效果。Layered 比較快, 是因為後面的 layer 可以馬上用到前面 layer 剛更正的結果。

次數越多, 解錯的越少, 但是需要的時間越長。SNR = 15 dB 時, 最多 8 次有 1.14% 的 codeword 解錯, 12 次降到 0.47%。再增加到 14 次是 0.38%, 時間也還在上限以內, 但是會用掉大部分的空檔。所以選 12 次, 把時間留給合成之後可能要多切的 pipeline。大部分的 codeword 很快就會結束, 16 dB 時平均只要 3 次。

硬體要記住兩種值:

- **總和**: 每個 bit 目前的 LLR, 共 648 個, 開始時是輸入的 LLR。
- **訊息**: 每條檢查式上次給每個 bit 的推測, 共 2376 個, 開始時是 0。

為什麼要記住訊息? 同一條檢查式在每次 iteration 都會再算一次。總和裡已經包含它上次給的推測, 如果不先減掉, 它就會把自己說過的話當成別人的意見, 越來越確定, 就算本來是錯的。

處理一條檢查式時, 對它用到的 7 或 8 個 bit 做這三步:

1. 總和減掉這條檢查式上次給的訊息, 得到其他來源的 LLR。
2. 找出絕對值最小和第二小的, 乘 0.875, 再加上正負號, 就是新的訊息。最小的那個 bit 用第二小的值, 其他 bit 用最小的值。
3. 新的訊息加回第 1 步的結果, 就是新的總和。

結束之後, 前 324 個總和的正負號就是 information bits, 大於等於 0 是 bit 0。輸出時會附上 `out_ok`, 表示檢查式是否全部成立。

`out_ok` 為 high 不保證答案一定對。雜訊很大時, decoder 可能停在**另一個合法的 codeword**: 檢查式全部成立, 但不是 TX 送的那一個。這種情況很少, SNR = 15 dB 時 30000 個 codeword 只有 1 個, 浮點的 decoder 也一樣。實際的系統會在資料裡再加一段 CRC (Cyclic Redundancy Check) 來發現它, 我們沒有做這一部分。

### Word Length

輸入的 LLR 在[第 5 章](05_llr.md#word-length)已經決定是 S3.1, 輸出只有 0 和 1, 所以要決定的都在內部。圖中看的是 FER, 和浮點的 decoder 用同一批 LLR 比較, 再換算成需要的 SNR 增加多少, 上限訂為 0.05 dB。SNR 用 15.5 dB, 因為 16 dB 時錯誤太少, 要跑很多資料。這裡兩者都最多做 8 次 iteration。結果如 Fig. 6-2 所示。

<div align="center">

![Fig. 6-2](fig/ldpc_width.svg)

**Fig. 6-2** LDPC_DEC 內部的位寬

</div>

| 訊號 | 選定的格式 | Bits | 說明 |
|---|:---:|:---:|---|
| 訊息 | S4.1 | 6 | 範圍是 ±15.5。少 1 個 bit 時, 需要的 SNR 會多 0.5 dB |
| 總和 | S6.1 | 8 | 範圍是 ±63.5。少 1 個 bit 時, 需要的 SNR 會多 0.09 dB |

- **間隔** (右圖): 訊息和總和都用 1/2, 和輸入相同。用 1 會多 0.22 dB, 用更細的 1/4 沒有好處。
- **超出範圍**: 訊息和總和都限制在最大值, 不能 overflow 變號。總和減掉舊訊息之後也限制在 8 bits, FER 不會變。
- **乘 0.875**: 不需要乘法器, 用 8 倍減掉 1 倍, 再切掉最低的 3 個 bit。這裡要直接切掉, 不要四捨五入。四捨五入時, 2 以下的訊息乘完還是原本的值, 等於沒有乘, 需要的 SNR 會多約 0.15 dB。

照這樣選, 需要的 SNR 沒有增加, 反而比浮點少一點 (不同的測試資料是 0.03 到 0.08 dB), 因為切掉小數讓小的訊息更保守, 對這個 code 剛好有幫助。

位寬是**建議值**, 不是規則。RTL 可以用別的位寬, 只要符合 6.4 的規則 7。照這個作法寫成的整數模型是 `02_fxp/fxp_models/ldpc_fxp.py`, 寫 RTL 時可以拿來逐步比對。

### Memory

總和需要 648 x 8 = 5184 bits。訊息全部存下來要 2376 x 6 = 14256 bits, 但是同一條檢查式的訊息只有兩種絕對值, 所以每條只要存 21 bits: 最小和第二小的絕對值 (各 5 bits)、最小的是第幾個 (3 bits)、8 個正負號。324 條共 6804 bits, 不到一半。

- **總和**放在 register: 每個 cycle 要同時讀和寫, 檢查時還要一次看到 648 個正負號。
- **訊息**放在 SRAM: 一格存一個 layer, 27 x 21 = 567 bits。每個 layer 只讀一次、寫一次, 而且不會在同一個 cycle, 所以 single-port 就夠用。用 6 塊 16 x 96 bits 並排。

### Hardware Architecture

648 bits 的 codeword 分成 24 個 **column**, 每個 column 有 27 bits。一個 layer 的 27 條檢查式, 在每個用到的 column 裡各用一個 bit, 所以電路有 27 份相同的 **lane**, 一個 cycle 處理一個 column。Fig. 6-3 是 `LDPC_DEC` 的硬體架構, 綠色圓圈是 pipeline 的第幾級。

<div align="center">

![Fig. 6-3](fig/ldpc_block.svg)

**Fig. 6-3** LDPC_DEC 的硬體架構

</div>

| Stage | 工作 | 說明 |
|:---:|---|---|
| 1 | 選 column | 從 24 個 column 選出 1 個, 也就是 27 個總和 |
| 2 | Rotate | 轉動 27 個總和的位置, 讓每個 lane 拿到自己的檢查式要用的 bit。同時展開舊的訊息 |
| 3 | Subtract | 減掉舊的訊息。結果放進 **Buffer**, 等新的訊息算好 |
| 4 | Min Search | 每個 cycle 比較一個值, 記住最小和第二小的。7 或 8 個 cycle 後得到答案 |
| 5 | x 0.875 | 得到新的訊息, 存進 **Message Memory** |
| 6 | Add | 從 Buffer 拿出第 3 級的結果, 加上新的訊息 |
| 7 | Limit | 限制在 8 bits, 寫回總和 |

**Rotate**: 檢查式和 bit 的對應關係, 在每個 27 x 27 的區塊裡都只是一個轉動量 (見 [6.1](#ldpc-code))。寫回去時不轉回原位, 下次使用時只轉相差的量, 所以只需要一組 Rotate。例如 column 0 在 layer 1 要轉 22, 在 layer 2 要轉 6。Layer 1 算完時它停在 22 的位置, 所以 layer 2 只要再轉 (6 - 22) mod 27 = 11。

**重疊的 layer**: 下一個 layer 不用等上一個全部寫回就可以開始。但是相鄰的 layer 有 4 到 5 個共用的 column, 太早讀會讀到舊的值。所以共用的 column 在上一個 layer 先寫, 在下一個 layer 最後才讀。每個 cycle 讀寫哪一個 column 是固定的, 由 `01_sw/gen/ldpc_schedule.py` 算好, 在 RTL 裡是三張表。

**檢查**: 每次 iteration 結束時, column 的轉動量都相同, 所以 324 條檢查式只是固定的接線和 XOR, 分成 3 cycles 算完。下一次 iteration 不等檢查的結果就先開始, 如果檢查式全部成立就停下來。這時新的總和還沒寫回, 所以答案不會被改到。

**時間**: 一次 iteration 是 **131 cycles**。24 個 column 從 400 MHz 的 `DEINTER` 經過 FIFO 進來, 輸出 information bits 時就開始收下一個 codeword。連續做滿 12 次時, 模擬中一個 codeword 最久是 1651 cycles, 低於上限 2100 cycles。

## 6.3 I/O Specification

| Signal name | Direction | Bit width | Definition |
|---|---|:---:|---|
| `clk` | input | 1 | 1.6 GHz clock. |
| `clk_slow` | input | 1 | 400 MHz clock, 給 `in_valid`、`in_ready`、`in_cw`、`in_llr` 使用. |
| `rst_n` | input | 1 | Asynchronous active-low reset. |
| `in_valid` | input | 1 | `in_cw` 和 `in_llr` 有效時為 high. |
| `in_ready` | output | 1 | 可以收資料時為 high。和 `in_valid` 都是 high 時才算收到一次. |
| `in_cw` | input | 2 | Codeword 編號, 範圍 [0, 2]. |
| `in_llr [0:26]` | input | 5 x 27 | 27 個 LLR, S3.1。一個 codeword 分 24 次輸入, 依照 bit 的順序. |
| `out_valid` | output | 1 | 其他 output 有效時為 high. |
| `out_cw` | output | 2 | Codeword 編號, 範圍 [0, 2]. |
| `out_bits` | output | 27 | Information bits, 一個 codeword 分 12 次輸出, 依照 bit 的順序. |
| `out_ok` | output | 1 | 這個 codeword 的檢查式全部成立時為 high. |

每條 lane 有一個 `LDPC_DEC`, 兩個的輸出就是 `MIMO_RX` 的輸出。一個資料 symbol 的 codeword 0 到 2 從 lane 0 輸出, 3 到 5 從 lane 1 輸出, 兩條 lane 不一定同時。

## 6.4 Specifications

`LDPC_DEC` 的規則:

1. Module name: `LDPC_DEC`。
2. Reset 是 **asynchronous**、**active-low**。Reset 後所有的 `out_` 訊號都要是 **0**。`out_valid` 為 low 時, 其他 `out_` 訊號也都要是 **0**。
3. 每 **4 µs** 要解完 3 個 codeword, 平均每個 2133 cycles。每個 codeword 最多 **2100 cycles**, 也就是 400 MHz 的 525 cycles。
4. 最多 **12 次** iteration, 檢查式全部成立時提早結束。
5. 輸出的 codeword 順序和輸入相同。一個 codeword 的 12 次輸出要在**連續的 12 個 cycle**, 後面的電路不能讓它停下來。
6. 檢查式沒有全部成立時, 還是要輸出 information bits, 但 `out_ok` 為 low。
7. 誤差用 FER 檢查: SNR = 15 dB, 至少 30000 個 codeword, RTL 解錯的數量最多是 golden 的 **1.14 倍**, 相當於需要的 SNR 多 **0.05 dB**。Golden 是浮點的 decoder, 同樣最多 12 次 iteration, 兩者用同一批 LLR。
8. `out_ok` 為 high 時, 輸出的 codeword 一定要符合全部的檢查式。

整個 `MIMO_RX` 的目標, 數值都是 **(待定)**:

| 項目 | 目標 |
|---|---|
| 資料速率 | 388.8 Mbps |
| FER | SNR = 16.5 dB 時不超過 1% |
| Clock | 1.6 GHz (QHY、MIMO_DET、LLR、LDPC_DEC), 800 MHz (QRD), 400 MHz (輸入、CHE、DEINTER) |
| 延遲 | 一個資料 symbol 收完之後, 12 µs 內輸出它的 information bits |
| 定點化的損失 | 合計 0.3 dB: CHE 0.05, QRD 0.05, MIMO_DET 和 LLR 0.15, LDPC 0.05 |

在浮點模擬中, 整個系統達到 FER = 1% 需要的 SNR 是 **15.1 dB**, 其中通道估計的誤差佔了約 1 dB。把 `CHE` 到 `LLR` 的輸入和輸出都捨入成選定的格式, `LDPC_DEC` 換成上面的整數模型, 結果是 **15.0 dB**, 所以定點化的損失預算還沒有用到, 留給 RTL 的誤差。這些模擬最多做 8 次 iteration, 12 次只會更好。

RTL 模擬 (還沒有合成) 的結果: SNR = 16.5 dB 時, 兩批資料共 1920 個 codeword 全部解對, 從一個資料 symbol 的最後一個 **y** 到它的最後一筆 information bits, 最多 **2.84 µs**。如果 **y** 一直用最快的速度送來 (每 5 cycles 一筆), 最多是 **2.90 µs**。這段時間花在哪裡, 見 [7.2 的 One Frame](07_integration.md#one-frame)。

## 6.5 Sample Waveform

輸入的波形和 [`DEINTER` 的輸出](05_llr.md#55-sample-waveform)相同, 因為兩個模組直接相連。

輸出一個 codeword 如 Fig. 6-4 所示。b0 到 b11 是 12 次輸出, 每次 27 bits, b0 的最低位是第 0 個 information bit。12 次一定連在一起, 中間沒有空檔。

<div align="center">

![Fig. 6-4](fig/ldpc_wave.svg)

**Fig. 6-4** LDPC_DEC 輸出一個 codeword, clk 是 1.6 GHz

</div>

`out_cw` 和 `out_ok` 在 12 次之中不會改變, 所以後面的電路看到第一筆 `out_ok`, 就知道整個 codeword 的檢查式有沒有全部成立。圖中是 codeword 0, 所以 `out_cw` 看起來一直是 0。

## 6.6 Note

還沒決定的項目:

| 項目 | 目前的建議 | 說明 |
|---|---|---|
| Code rate | 1/2 | 之後可能會加入其他 code rate |
| Clock | 1.6 GHz | 還沒有合成。最慢的可能是 Min Search, 它的比較不能切 pipeline, 但是取絕對值可以移到前一級 |
| 訊息的 memory | SRAM, 6 塊 16 x 96 bits | SRAM 太小時, 面積可能比 register 還大。RTL 可以切換, 合成後再比較 |
| 上面的系統目標 | 見 6.4 | RTL 模擬都有達到, 合成後再確認 clock |

---

[目錄](SPEC.md) | 上一章: [Chapter 5. LLR and Deinterleaver](05_llr.md) | 下一章: [Chapter 7. System Integration](07_integration.md)
