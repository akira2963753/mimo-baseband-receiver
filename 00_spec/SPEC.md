# MIMO Baseband Receiver SPEC

> v0.31 (2026-12-27), `MIMO_DET` 由 4 級 pipeline 改為 6 級, `MIMO_RX` 加入 reset synchronizer, 相關的時間和容量依此更新。整個 `MIMO_RX` 已通過 RTL 模擬、合成和 1 個 frame 的 gate-level 模擬, 尚未進行 layout。

本文件定義一個 4x4 MIMO-OFDM 接收機的硬體規格, 並說明各項設計所需的觀念、選擇的依據和計算的例子。

## 章節

各章依照資料的處理順序安排, 只使用先前章節已定義的觀念。第 3 章起, 每章開頭列出該章的輸入和輸出。

| 章 | 內容 | 讀完之後可以得知 |
|:---:|---|---|
| [1. System Model](01_system_model.md) | 16-PSK、MIMO、OFDM、pilot、更正碼、frame 格式 | 傳送的訊號、接收的訊號 **y**(k), 以及資料速率的來源 |
| [2. System Architecture](02_architecture.md) | 處理流程、時間限制、處理單位、數字格式、`MIMO_RX` 的介面 | 模組的劃分, 以及所有模組共用的規則 |
| [3. Channel Estimation](03_che.md) | `CHE` | 由 pilot 估計通道 **H** 的方法 |
| [4. QR Decomposition](04_qrd.md) | `QRD`、`QHY` | 將 **H** 分解為 **Q** 和 **R**, 使符號可以逐一求解的方法 |
| [5. MIMO Detector](05_mimo_det.md) | `MIMO_DET` | 搜尋最可能的 **x** 的方法, 以及 LLR 所需的距離 |
| [6. LLR and Deinterleaver](06_llr.md) | `LLR`、`DEINTER` | 由距離計算每個 bit 的可信程度, 並還原順序的方法 |
| [7. LDPC Decoder](07_ldpc.md) | `LDPC_DEC` | 更正錯誤並輸出 information bits 的方法 |
| [8. System Integration](08_integration.md) | 整個 `MIMO_RX` | 模組的時間安排和連接、系統的目標、結果和驗證 |

第 3 到 7 章的結構相同: **Preliminary** 說明所需的觀念, **Design** 說明算法、位寬和硬體架構, 其後是 **I/O Specification**、**Specifications**、**Sample Waveform** 和 **Note**。Specifications 列出可以檢查的規則。標示 **(待定)** 的項目尚未決定, 整理於各章的 Note。

## 模組

`QHY` 到 `LDPC_DEC` 各有兩份, 原因見 [Two Lanes](02_architecture.md#23-two-lanes)。

| 模組 | 功能 | 運算的週期 | 規則 |
|---|---|---|:---:|
| `MIMO_RX` | Top module | | [2.10](02_architecture.md#210-specifications) |
| `CHE` | 以 pilot 估計通道 **H** | 每個 frame | [3.4](03_che.md#34-specifications) |
| `QRD` | 將 **H** 分解為 **Q** 和 **R** | 每個 frame | [4.6](04_qrd.md#46-specifications) |
| `QHY` | 計算 **Q**<sup>H</sup>**y** | 每個資料 symbol | [4.6](04_qrd.md#46-specifications) |
| `MIMO_DET` | 搜尋最可能的 **x**, 並計算 LLR 所需的距離 | 每個資料 symbol | [5.4](05_mimo_det.md#54-specifications) |
| `LLR` | 計算每個 bit 的可信程度 | 每個資料 symbol | [6.5](06_llr.md#65-specifications) |
| `DEINTER` | 還原 bit 的順序 | 每個資料 symbol | [6.5](06_llr.md#65-specifications) |
| `LDPC_DEC` | 更正錯誤, 輸出 information bits | 每個資料 symbol | [7.4](07_ldpc.md#74-specifications) |
