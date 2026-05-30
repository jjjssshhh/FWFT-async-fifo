`timescale 1ns / 1ps
//==============================================================================
// 모듈명 : async_FIFO
// 기  능 : 쓰기/읽기 클럭이 독립적인 비동기 FIFO.
//          Gray code 포인터 + 2-FF 동기화기로 CDC 안전성을 보장한다.
//
// 포인터 구조:
//   wt_ptr, rd_ptr은 (sz+1)비트 이진 카운터.
//   하위 sz비트: BRAM 주소 인덱스
//   최상위 비트: 한 바퀴 감은 여부 구분 (Full/Empty 판별용 오버플로 비트)
//
// Gray code 변환:
//   binary → Gray: gray = (binary >> 1) ^ binary
//   변환된 Gray 포인터를 2-FF 동기화기로 상대 도메인에 전달.
//
// Empty 판별 (rclk 도메인):
//   rd_ptr_gray == wt_ptr_gray_sync → 같은 위치 → Empty
//
// Full 판별 (wclk 도메인):
//   wt_ptr_gray == {~rd_ptr_gray_sync[sz:sz-1], rd_ptr_gray_sync[sz-2:0]}
//   → 상위 2비트만 반전: wt_ptr이 rd_ptr보다 정확히 N칸 앞 (Full)
//   Gray code에서 한 바퀴 차이나는 두 값은 상위 2비트의 부호가 반전됨.
//
// 주의사항:
//   동기화 지연(2클럭)으로 인해 실제 Full/Empty보다 보수적으로 판단.
//   즉, 실제로 쓸 수 있어도 Full로 판단하거나,
//   읽을 수 있어도 Empty로 판단하는 경우가 발생할 수 있음 → 안전한 설계.
//==============================================================================

module async_FIFO
  #(
    parameter SIZE  = 8,    // 데이터 비트 폭
    parameter mSIZE = 256   // FIFO 깊이 (최소 3 이상)
  )(
    input              rclk,
    input              wclk,
    input              rstn,
    input  [SIZE-1:0]  in_dt,
    input              wt_valid,   // 쓰기 요청 (AXI-Stream s_tvalid 호환)
    input              rd_ready,   // 읽기 요청 (AXI-Stream m_tready 호환)
    output reg         rd_valid,   // 읽기 데이터 유효 (1클럭 후 ot_dt 유효)
    output             full_n,     // FIFO 여유 있음 (0 = Full)
    output             empty_n,    // FIFO 데이터 있음 (0 = Empty)
    output reg [SIZE-1:0] ot_dt
  );

  localparam sz = $clog2(mSIZE);  // 주소 비트 폭

  reg [SIZE-1:0] memory [0:mSIZE-1];
  reg [sz:0] wt_ptr, rd_ptr;                         // 이진 포인터 (sz+1 비트)
  reg [sz:0] wt_ptr_gray_ff, rd_ptr_gray_ff;         // Gray code 변환 결과
  reg [sz:0] wt_ptr_gray_ff_sync, rd_ptr_gray_ff_sync; // 2-FF 동기화 결과

  // wt_ptr_gray → rclk 도메인 동기화
  sync_2dff #(.SIZE(SIZE)) s2d0 (
    .clk(rclk), .rstn(rstn),
    .in_dt(wt_ptr_gray_ff), .ot_dt(wt_ptr_gray_ff_sync)
  );
  // rd_ptr_gray → wclk 도메인 동기화
  sync_2dff #(.SIZE(SIZE)) s2d1 (
    .clk(wclk), .rstn(rstn),
    .in_dt(rd_ptr_gray_ff), .ot_dt(rd_ptr_gray_ff_sync)
  );

  // Empty: 읽기 포인터와 동기화된 쓰기 포인터가 같으면 비어있음
  assign empty_n = !(rd_ptr_gray_ff == wt_ptr_gray_ff_sync);

  // Full: 쓰기 포인터 Gray code의 상위 2비트가 동기화된 읽기 포인터와 반전 관계
  assign full_n  = !(wt_ptr_gray_ff == {~rd_ptr_gray_ff_sync[sz:sz-1],
                                          rd_ptr_gray_ff_sync[sz-2:0]});

  // --- 쓰기 로직 (wclk 도메인) ---
  always@(posedge wclk or negedge rstn)begin
    if(!rstn)begin
      wt_ptr        <= {(sz+1){1'b0}};
      wt_ptr_gray_ff <= {(sz+1){1'b0}};
    end
    else begin
      if(wt_valid && full_n)begin
        memory[wt_ptr[sz-1:0]] <= in_dt;
        wt_ptr                 <= wt_ptr + 1;
        // 이진 포인터를 Gray code로 변환하여 CDC 전달
        wt_ptr_gray_ff         <= ((wt_ptr+1) >> 1) ^ (wt_ptr+1);
      end
    end
  end

  // --- 읽기 로직 (rclk 도메인) ---
  always@(posedge rclk or negedge rstn)begin
    if(!rstn)begin
      rd_ptr        <= {(sz+1){1'b0}};
      rd_ptr_gray_ff <= {(sz+1){1'b0}};
      rd_valid      <= 1'b0;
      ot_dt         <= 0;
    end
    else begin
      if(rd_ready && empty_n)begin
        rd_valid       <= 1'b1;
        ot_dt          <= memory[rd_ptr[sz-1:0]];
        rd_ptr         <= rd_ptr + 1;
        rd_ptr_gray_ff <= ((rd_ptr+1) >> 1) ^ (rd_ptr+1);
      end
      else rd_valid <= 1'b0;
    end
  end

endmodule
