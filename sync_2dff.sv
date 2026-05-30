`timescale 1ns / 1ps
//==============================================================================
// 모듈명 : sync_2dff
// 기  능 : 2-FF 동기화기. 서로 다른 클럭 도메인 간 신호 전달 시
//          메타스테이빌리티(Metastability) 전파 확률을 억제한다.
//
// 사용 위치:
//   async_FIFO에서 Gray code 포인터를 상대 클럭 도메인으로 전달할 때 사용.
//   - wt_ptr_gray (wclk 도메인) → rclk 도메인 동기화
//   - rd_ptr_gray (rclk 도메인) → wclk 도메인 동기화
//
// Gray code를 사용하는 이유:
//   멀티비트 이진 포인터는 CDC 시 여러 비트가 동시에 전이(transition)하여
//   메타스테이블 상태가 발생할 수 있다.
//   Gray code는 한 번에 1비트만 바뀌므로 2-FF 동기화기와 조합 시
//   포인터 오염 없이 안전하게 전달된다.
//==============================================================================

module sync_2dff
  #(
    parameter SIZE = 7
  )(
    input          clk,
    input          rstn,
    input  [SIZE:0] in_dt,   // 동기화할 입력 (소스 클럭 도메인)
    output [SIZE:0] ot_dt    // 동기화된 출력 (목적 클럭 도메인, 2클럭 지연)
  );

  reg [SIZE:0] q0, q1;  // 2단 FF 체인

  always@(posedge clk or negedge rstn)begin
    if(!rstn)begin
      q0 <= {(SIZE+1){1'b0}};
      q1 <= {(SIZE+1){1'b0}};
    end
    else begin
      q0 <= in_dt;  // 1단: 메타스테이블 상태 포착
      q1 <= q0;     // 2단: 안정된 값 출력
    end
  end

  assign ot_dt = q1;

endmodule
