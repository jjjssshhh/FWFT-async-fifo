`timescale 1ns / 1ps
//==============================================================================
// 모듈명 : FWFT_FIFO_bit
// 기  능 : 8bit 입력 4개를 모아 32bit 워드로 조합한 뒤 async_FIFO에 저장하는
//          FWFT FIFO. FPGA 실보드 검증(ILA 비트스트림)을 위해 설계된 변형 버전.
//
// FWFT_FIFO와의 차이점:
//   - 쓰기단에 8bit×4 → 32bit 패킹 로직 추가 (wcnt, buffer, 상태머신)
//   - reg0를 외부로 노출하지 않고 내부에 선언하여 m_axis_tdata로 ILA에 연결
//   - mSIZE = 100 (고정)
//
// 쓰기 상태머신 (wclk 도메인):
//   ZERO: wt_valid가 들어오는 동안 8bit 데이터를 buffer에 누적 (wcnt 증가)
//   ONE : wcnt == 3에서 마지막 바이트와 함께 32bit 워드를 하위 FIFO에 기록
//         → 1클럭 후 ZERO로 복귀
//
// ILA 디버그 연결:
//   m_axis_tdata: reg0를 ILA에 연결하여 출력 데이터 실시간 모니터링
//   (* mark_debug="true" *) 속성으로 Vivado 합성 시 ILA 프로브로 자동 연결
//==============================================================================

// 전역 enum 선언 (FWFT_FIFO_bit 모듈 내 상태머신용)
typedef enum reg[2:0] { ZERO, ONE, TWO, THREE, FOUR } st_t;
st_t wt_state, wt_next_state;

module FWFT_FIFO_bit
  #(
    parameter SIZE   = 8,   // 입력 데이터 폭 (8bit, 4개 누적 후 32bit 생성)
    parameter INSIZE = 32   // async_FIFO 저장 단위 / FWFT 출력 폭
  )(
    input              rclk,       // 읽기 클럭 (m_axis_aclk)
    input              wclk,       // 쓰기 클럭 (s_axis_aclk)
    input              rstn,       // 리셋 (active low)
    input  [SIZE-1:0]  in_dt,      // 8bit 입력 데이터 (s_axis_tdata)
    input              wt_valid,   // 쓰기 요청 (s_axis_tvalid)
    input              rd_ready,   // 읽기 준비 (m_axis_tready)
    output             rd_valid,   // 출력 유효 (m_axis_tvalid)
    output             wt_ready    // 쓰기 가능 (s_axis_tready)
  );

  // reg0: ILA 연결을 위해 내부 선언 후 mark_debug 프로브로 노출
  reg [INSIZE-1:0] reg0;
  (* mark_debug="true" *) wire [INSIZE-1:0] m_axis_tdata;
  assign m_axis_tdata = reg0;

  reg  [INSIZE-1:0] buffer;       // 8bit 입력 누적 버퍼
  reg  [2:0]        wcnt;         // 누적 바이트 수 (0~3)
  reg               wt_valid_in;  // 하위 async_FIFO 쓰기 요청
  logic             rd_ready_in;  // 하위 async_FIFO 프리페치 요청
  wire              empty_n_in;
  reg  [INSIZE-1:0] in_dt_in;
  reg  [INSIZE-1:0] ot_dt_in;
  reg               rd_valid_in;
  reg  [INSIZE-1:0] reg1;
  reg               reg0_chk, reg1_chk;

  localparam msize = 100;
  localparam sz = $clog2(msize);
  reg [sz:0] ocnt;
  reg        rd_out_cnt;

  // --- 하위 비동기 FIFO ---
  async_FIFO #(.SIZE(INSIZE), .mSIZE(msize)) afifo0 (
    .rclk(rclk),       .rstn(rstn),
    .in_dt(in_dt_in),  .wclk(wclk),
    .wt_valid(wt_valid_in),
    .rd_ready(rd_ready_in),
    .ot_dt(ot_dt_in),
    .full_n(wt_ready),
    .empty_n(empty_n_in),
    .rd_valid(rd_valid_in)
  );

  // --- 쓰기 상태 등록 (wclk) ---
  always@(posedge wclk or negedge rstn)begin
    if(!rstn) wt_state <= ZERO;
    else      wt_state <= wt_next_state;
  end

  // --- 쓰기 다음 상태 결정 ---
  // ZERO: 4바이트 누적 중, wcnt==3 도달 시 ONE으로 전이
  // ONE : 32bit 워드를 하위 FIFO에 기록 후 즉시 ZERO 복귀
  always@(*)begin
    if(!rstn) wt_next_state = ZERO;
    else begin
      wt_next_state = wt_state;
      case(wt_state)
        ZERO: if(wt_ready && wcnt == 3) wt_next_state = ONE;
        ONE:  wt_next_state = ZERO;
        default: begin end
      endcase
    end
  end

  // --- 쓰기 데이터 처리 (wclk) ---
  always@(posedge wclk or negedge rstn)begin
    if(!rstn)begin
      wcnt <= 0; buffer <= 0; wt_valid_in <= 0;
    end
    else begin
      case(wt_next_state)
        ZERO: begin
          wt_valid_in <= 0;
          if(wt_valid)begin
            // 8bit 데이터를 32bit 버퍼의 해당 바이트 위치에 삽입
            buffer <= buffer | (in_dt << wcnt*8);
            wcnt   <= wcnt + 1;
          end
        end
        ONE: begin
          wt_valid_in <= 1;
          // 마지막 바이트 포함한 완성 32bit 워드를 하위 FIFO에 전달
          in_dt_in <= buffer | (in_dt << wcnt*8);
          buffer   <= 0;
          wcnt     <= 0;
        end
        default: begin end
      endcase
    end
  end

  // --- FWFT 출력 버퍼 로직 (rclk 도메인) ---
  // FWFT_FIFO와 동일한 2-레지스터 Skid Buffer 구조
  always@(posedge rclk or negedge rstn)begin
    if(!rstn)begin
      reg0 <= 0; reg0_chk <= 0;
      reg1 <= 0; reg1_chk <= 0;
      ocnt <= 0;
    end
    else begin
      case({rd_valid_in, rd_out_cnt})
        2'b00: ocnt <= ocnt;
        2'b01: ocnt <= ocnt - 1;
        2'b10: ocnt <= ocnt + 1;
        2'b11: ocnt <= ocnt;
      endcase

      case(ocnt)
        0: begin
          if(rd_valid_in && !rd_out_cnt)begin
            reg0 <= ot_dt_in; reg0_chk <= 1;
          end
        end
        1: begin
          if(!rd_valid_in && rd_out_cnt)begin
            reg0_chk <= 0;
          end
          else if(rd_valid_in && rd_out_cnt)begin
            if(!reg1_chk)begin
              reg0 <= ot_dt_in; reg0_chk <= 1;
            end
            else begin
              reg0 <= reg1; reg1 <= ot_dt_in;
              reg0_chk <= 1; reg1_chk <= 1;
            end
          end
          else if(rd_valid_in && !rd_out_cnt)begin
            reg1 <= ot_dt_in; reg1_chk <= 1;
          end
        end
        2: begin
          if(!rd_valid_in && rd_out_cnt)begin
            reg0 <= reg1; reg1 <= ot_dt_in;
            reg0_chk <= 1; reg1_chk <= 0;
          end
          else if(rd_valid_in && rd_out_cnt)begin
            reg0 <= reg1; reg1 <= ot_dt_in;
            reg0_chk <= 1; reg1_chk <= 1;
          end
        end
        3: begin
          if(!rd_valid_in && rd_out_cnt)begin
            reg0 <= reg1; reg1 <= ot_dt_in;
            reg0_chk <= 1; reg1_chk <= 1;
          end
          else if(rd_valid_in && rd_out_cnt)begin
            reg0 <= reg1; reg1 <= ot_dt_in;
            reg0_chk <= 1; reg1_chk <= 1;
          end
        end
        default: begin end
      endcase
    end
  end

  assign rd_out_cnt  = reg0_chk && rd_ready;
  assign rd_ready_in = empty_n_in && (ocnt <= 1);
  assign rd_valid    = reg0_chk;

endmodule
