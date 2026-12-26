# MIMO Baseband Receiver SPEC

> v0.29 (2026-12-26), 每章補上觀念的說明和例子, 新增第 7 章系統整合和附錄 A 名詞表。規格沒有改變。各個模組和 `MIMO_RX` 的 RTL 都已完成並通過模擬, 還沒有合成。

這份文件定義一個 4x4 MIMO-OFDM 接收機的硬體規格, 同時也是一份教學文件: 每個設計都從需要的觀念開始講, 說明為什麼這樣做, 並附上可以自己驗算的例子。

每章講一個部分, 各放在一個檔案, 寫法大致固定: **Preliminary** 講需要的觀念, **Design Description** 講硬體要做什麼, **Specifications** 列出可以檢查的規則。標 **(待定)** 的項目還沒決定, 整理在每章最後的 Note。

所有模組共用的規則寫在第 1 章: 數字的格式和 port 的寫法見 [Number Format](01_input.md#number-format), 測試時誤差怎麼算見 [Allowed Error](01_input.md#allowed-error)。

整個接收機由下面的模組組成, 點章號可以打開那一章。`QHY` 到 `LDPC_DEC` 有兩份, 原因見 [Two Lanes](01_input.md#two-lanes):

| 章 | 模組 | 工作 | 多久做一次 |
|:---:|---|---|---|
| [1](01_input.md) | `MIMO_RX` | Top module, 定義輸入介面 | |
| [2](02_che.md) | `CHE` | 用 pilot 算出通道 **H** | 每個 frame |
| [3](03_qrd.md) | `QRD` | 把 **H** 分解成 **Q** 和 **R** | 每個 frame |
| [3](03_qrd.md) | `QHY` | 把 **y** 乘上 **Q** 的共軛轉置 | 每個資料 symbol |
| [4](04_mimo_det.md) | `MIMO_DET` | 找出最可能的 **x** 和算 LLR 要用的距離 | 每個資料 symbol |
| [5](05_llr.md) | `LLR` | 算出每個 bit 有多可信 | 每個資料 symbol |
| [5](05_llr.md) | `DEINTER` | 還原 bit 的順序 | 每個資料 symbol |
| [6](06_ldpc.md) | `LDPC_DEC` | 更正錯誤, 輸出 information bits | 每個資料 symbol |
| [7](07_integration.md) | `MIMO_RX` | 把所有模組接起來, 處理三個 clock 和 flow control | |
| [A](A_terms.md) | | 名詞和符號的整理 | |

## 怎麼讀

第一次讀時, 建議照章節的順序, 先看每章的 Preliminary 和 Algorithm, 位寬和硬體架構可以之後再回來看。想找特定的主題時:

| 想知道 | 看這裡 |
|---|---|
| 整個系統在做什麼 | [1.2 System Flow](01_input.md#system-flow) |
| 255、122、1944 這些數字怎麼來的 | [1.2 Frame Format](01_input.md#frame-format) |
| 每個模組一次處理多少資料 | [1.2 Processing Units](01_input.md#processing-units) |
| 為什麼要平滑和內插 | [2.1 Interpolation and Smoothing](02_che.md#interpolation-and-smoothing) |
| QR decomposition 怎麼幫忙解出 **x** | [3.1 A Small Example](03_qrd.md#a-small-example) |
| Best-First 怎麼搜尋 | [4.1 A Small Example](04_mimo_det.md#a-small-example) |
| LLR 是什麼, 為什麼要打散 bit | [5.1](05_llr.md#51-preliminary) |
| LDPC 怎麼更正錯誤 | [6.1 Min-Sum Decoding](06_ldpc.md#min-sum-decoding) |
| 三個 clock 怎麼接, 一個 frame 的時間怎麼分配 | [7.2](07_integration.md#72-design-description) |
