`timescale 1ns / 1ps
//==============================================================================
// 모듈명 : FWFT_FIFO (First-Word Fall-Through FIFO)
// 기  능 : 비동기 FIFO(async_FIFO) 위에 FWFT 동작을 구현한 래퍼.
//          표준 FIFO는 rd_ready를 인가한 다음 클럭에 데이터가 나오지만,
//          FWFT는 데이터가 FIFO에 들어오는 즉시 출력단(reg0)에 미리 적재하여
//          rd_ready와 동시에 바로 유효한 데이터를 제공한다.
//
// 버퍼 구조 (2-레지스터 Skid Buffer):
//   reg0  : 소비자에게 노출되는 출력 레지스터 (rd_valid=reg0_chk로 제어)
//   reg1  : 쉐도우 버퍼. reg0가 소비되기 전에 다음 데이터를 미리 보관.
//   ot_dt_in: 하위 async_FIFO의 출력 (프리페치 데이터)
//
// ocnt (유효 버퍼 카운트):
//   0: reg0, reg1, ot_dt_in 모두 비어있음
//   1: reg0만 유효
//   2: reg0, reg1 유효
//   3: reg0, reg1, ot_dt_in 모두 유효 (버퍼 포화)
//
// 상태 전이 조건:
//   rd_valid_in (프리페치 발생): ocnt++
//   rd_out_cnt  (소비자 읽기):   ocnt--
//   동시 발생 시: ocnt 유지
//
// 프리페치 제어:
//   rd_ready_in = empty_n_in && (ocnt <= 1)
//   → ocnt가 2 이상이면 하위 FIFO에서 더 이상 가져오지 않음 (backpressure)
//
// 클럭 도메인:
//   wclk: 쓰기 측 (하위 async_FIFO의 wclk)
//   rclk: 읽기 측, FWFT 버퍼 로직 동작
//==============================================================================

module FWFT_FIFO
  #(
    parameter SIZE  = 8,   // 하위 async_FIFO 입력 데이터 폭
    parameter INSIZE = 32  // FWFT 출력 데이터 폭 (async_FIFO 저장 단위)
  )(
    input              rclk,
    input              wclk,
    input              rstn,
    input  [SIZE-1:0]  in_dt,
    input              wt_valid,   // 쓰기 요청
    input              rd_ready,   // 소비자 읽기 준비
    output             rd_valid,   // 출력 데이터 유효 (reg0에 유효 데이터 존재)
    output             wt_ready,   // 쓰기 가능 (하위 FIFO Full이 아님)
    output reg [INSIZE-1:0] reg0   // FWFT 출력 데이터
  );

  reg  [INSIZE-1:0] buffer;        // 사용하지 않는 레거시 버퍼 (현재 버전 미사용)
  reg  [2:0]        wcnt;
  reg               wt_valid_in;   // 하위 async_FIFO 쓰기 요청
  logic             rd_ready_in;   // 하위 async_FIFO 읽기 요청 (프리페치 제어)
  wire              empty_n_in;    // 하위 async_FIFO 비어있지 않음
  reg  [INSIZE-1:0] in_dt_in;     // 하위 async_FIFO 쓰기 데이터
  reg  [INSIZE-1:0] ot_dt_in;     // 하위 async_FIFO 읽기 데이터 (프리페치)
  reg               rd_valid_in;   // 하위 async_FIFO 읽기 완료 (프리페치 발생)

  reg  [INSIZE-1:0] reg1;          // 쉐도우 버퍼
  reg               reg0_chk;      // reg0 유효 플래그
  reg               reg1_chk;      // reg1 유효 플래그

  typedef enum reg[2:0] { ZERO, ONE, TWO, THREE, FOUR } st_t;
  st_t rd_state, rd_next_state, wt_state, wt_next_state;

  // --- 하위 비동기 FIFO 인스턴스 ---
  async_FIFO #(.SIZE(INSIZE)) afifo0 (
    .rclk(rclk),       .rstn(rstn),
    .in_dt(in_dt_in),  .wclk(wclk),
    .wt_valid(wt_valid_in),
    .rd_ready(rd_ready_in),
    .ot_dt(ot_dt_in),
    .full_n(wt_ready),
    .empty_n(empty_n_in),
    .rd_valid(rd_valid_in)
  );

  // --- 쓰기 로직: 입력을 그대로 하위 FIFO에 전달 ---
  always@(posedge wclk or negedge rstn)begin
    if(!rstn)begin
      wcnt        <= 0;
      buffer      <= 0;
      wt_valid_in <= 0;
    end
    else begin
      if(wt_valid)begin
        wt_valid_in <= 1;
        in_dt_in    <= in_dt;
      end
      else wt_valid_in <= 0;
    end
  end

  // --- FWFT 출력 버퍼 로직 (rclk 도메인) ---
  reg [31:0] ocnt, pre_ocnt;  // 유효 버퍼 카운트 (0~3)
  reg        rd_chk1;
  reg        rd_out_cnt;      // 소비자가 reg0를 읽어가는 신호

  always@(posedge rclk or negedge rstn)begin
    if(!rstn)begin
      reg0     <= 0; reg0_chk <= 0;
      reg1     <= 0; reg1_chk <= 0;
      ocnt     <= 0; pre_ocnt <= 0;
    end
    else begin
      pre_ocnt <= ocnt;

      // ocnt 업데이트: 프리페치(+1)와 소비(-1)를 동시에 처리
      case({rd_valid_in, rd_out_cnt})
        2'b00: ocnt <= ocnt;      // 변화 없음
        2'b01: ocnt <= ocnt - 1; // 소비만 발생
        2'b10: ocnt <= ocnt + 1; // 프리페치만 발생
        2'b11: ocnt <= ocnt;     // 동시 발생 → 유지
      endcase

      // 버퍼 상태별 데이터 이동 로직
      case(ocnt)

        // ocnt=0: 비어있음. 프리페치 데이터를 reg0에 즉시 적재 (FWFT 핵심)
        0: begin
          if(rd_valid_in && !rd_out_cnt)begin
            reg0     <= ot_dt_in;
            reg0_chk <= 1;
          end
        end

        // ocnt=1: reg0만 유효.
        //   소비만: reg0 비움
        //   프리페치만: reg1에 적재
        //   동시: reg0에 새 데이터 적재 (reg1 있으면 reg1 우선 사용)
        1: begin
          if(!rd_valid_in && rd_out_cnt)begin
            reg0_chk <= 0;
          end
          else if(rd_valid_in && rd_out_cnt)begin
            if(!reg1_chk)begin
              reg0     <= ot_dt_in;
              reg0_chk <= 1;
            end
            else begin
              reg0      <= reg1;
              reg1      <= ot_dt_in;
              reg0_chk  <= 1;
              reg1_chk  <= 1;
            end
          end
          else if(rd_valid_in && !rd_out_cnt)begin
            reg1     <= ot_dt_in;
            reg1_chk <= 1;
          end
        end

        // ocnt=2: reg0, reg1 모두 유효.
        //   소비만: reg0 ← reg1 (시프트)
        //   동시:   reg0 ← reg1, reg1 ← 새 프리페치
        2: begin
          if(!rd_valid_in && rd_out_cnt)begin
            reg0     <= reg1;
            reg1     <= ot_dt_in;
            reg0_chk <= 1;
            reg1_chk <= 0;
          end
          else if(rd_valid_in && rd_out_cnt)begin
            reg0     <= reg1;
            reg1     <= ot_dt_in;
            reg0_chk <= 1;
            reg1_chk <= 1;
          end
        end

        // ocnt=3: reg0, reg1, ot_dt_in 모두 유효 (포화 상태).
        //   소비 시: reg0 ← reg1, reg1 ← ot_dt_in으로 파이프라인 시프트
        3: begin
          if(!rd_valid_in && rd_out_cnt)begin
            reg0     <= reg1;
            reg1     <= ot_dt_in;
            reg0_chk <= 1;
            reg1_chk <= 1;
          end
          else if(rd_valid_in && rd_out_cnt)begin
            reg0     <= reg1;
            reg1     <= ot_dt_in;
            reg0_chk <= 1;
            reg1_chk <= 1;
          end
        end

        default: begin end  // 비정상 상태 (발생하지 않아야 함)

      endcase
    end
  end

  // reg0가 소비됨: rd_ready가 오면 reg0 비움 신호
  assign rd_out_cnt  = reg0_chk && rd_ready;
  // 프리페치 허용: 하위 FIFO에 데이터 있고, 버퍼에 여유 있을 때 (ocnt <= 1)
  assign rd_ready_in = empty_n_in && (ocnt <= 1);
  // 출력 유효: reg0에 유효한 데이터가 있을 때
  assign rd_valid    = reg0_chk;

endmodule
