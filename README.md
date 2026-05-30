# FWFT-async-fifo

Gray code 포인터 기반 비동기 FIFO 위에 First-Word Fall-Through(FWFT) 동작을 구현한 프로젝트.

## 구성

| 파일 | 설명 |
|---|---|
| `async_FIFO.sv` | Gray code + 2-FF 동기화 비동기 FIFO |
| `sync_2dff.sv` | 2-FF CDC 동기화기 |
| `FWFT_FIFO.sv` | FWFT 래퍼 (2-레지스터 Skid Buffer) |
| `FWFT_FIFO_bit.sv` | 8bit×4 → 32bit 패킹 + ILA 비트스트림용 변형 |
| `axis_fifo_wrapper.sv` | AXI-Stream 인터페이스 래퍼 |
| `TOP_make_bitstream.sv` | FPGA 비트스트림 검증용 최상위 |
| `tb.sv` | 랜덤 읽기/쓰기 데이터 무결성 검증 테스트벤치 |

## 주요 설계 포인트

- **Gray code CDC**: 멀티비트 포인터를 1비트씩 전이하는 Gray code로 변환 후 2-FF 동기화
- **Full/Empty 판별**: 상위 2비트 반전으로 포인터 1바퀴 차이 감지
- **FWFT**: reg0(출력) + reg1(쉐도우) 2-레지스터 구조로 rd_ready와 동시에 데이터 제공
- **ILA 검증**: mark_debug 속성으로 실보드에서 내부 신호 실시간 모니터링

## 개발 환경

- **Tool**: Vivado 2024.2
- **Target Board**: Basys3 (Artix-7)
