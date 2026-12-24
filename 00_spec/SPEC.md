# MIMO Baseband Receiver SPEC

> v0.15 (2026-12-24), 第 1 到 3 章比較完整, 第 4 到 6 章是雛形。`CHE`、`QRD`、`QHY`、`MIMO_DET` 的 I/O 位寬和容許誤差已經確定。

這份文件定義一個 4x4 MIMO-OFDM 接收機的硬體規格。每章講一個部分, 各放在一個檔案, 寫法固定: **Preliminary** 講需要的觀念, **Design Description** 講硬體要做什麼, **Specifications** 列出可以檢查的規則。標 **(待定)** 的項目還沒決定, 整理在每章最後的 Note。

所有模組共用的規則寫在第 1 章: 數字的格式和 port 的寫法見 [Number Format](01_input.md#number-format), 測試時誤差怎麼算見 [Allowed Error](01_input.md#allowed-error)。

整個接收機由下面的模組組成, 點章號可以打開那一章:

| 章 | 模組 | 工作 | 多久做一次 |
|:---:|---|---|---|
| [1](01_input.md) | `MIMO_RX` | Top module, 定義輸入介面 | |
| [2](02_che.md) | `CHE` | 用 pilot 算出通道 **H** | 每個 frame |
| [3](03_qrd.md) | `QRD` | 把 **H** 分解成 **Q** 和 **R** | 每個 frame |
| [3](03_qrd.md) | `QHY` | 把 **y** 乘上 **Q** 的共軛轉置 | 每個資料 symbol |
| [4](04_mimo_det.md) | `MIMO_DET` | 找出最可能的 **x** | 每個資料 symbol |
| [5](05_llr.md) | `LLR` | 算出每個 bit 有多可信 | 每個資料 symbol |
| [5](05_llr.md) | `DEINTER` | 還原 bit 的順序 | 每個資料 symbol |
| [6](06_ldpc.md) | `LDPC_DEC` | 更正錯誤, 輸出 information bits | 每個資料 symbol |
