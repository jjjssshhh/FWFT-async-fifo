`timescale 1ns / 1ps
//==============================================================================
// 모듈명 : TOP_make_bitstream
// 기  능 : FPGA 실보드 비트스트림 생성 및 ILA 검증을 위한 최상위 모듈.
//          FWFT_FIFO를 단일 클럭으로 구동하여 ILA로 내부 신호를 관찰한다.
//
// 구성:
//   clk_wiz_0: 보드 클럭(master_clk)에서 clk_1, clk_2 생성
//   FWFT_FIFO: clk_1으로 읽기/쓰기 통일 (단일 클럭 모드)
//              → ILA 트리거 타이밍 단순화를 위해 같은 클럭 사용
//
// 주의:
//   실제 비동기 FIFO 검증은 axis_fifo_wrapper(이종 클럭)를 사용.
//   이 모듈은 FWFT 버퍼 로직 자체의 기능 검증 목적.
//
// 핀 속성:
//   (* IOB = "TRUE" *): rd_valid, wt_ready를 IOB 레지스터에 배치.
//   출력 셋업타임 개선 및 글리치 감소 효과.
//==============================================================================

module TOP_make_bitstream
#(
    parameter SIZE   = 8,
    parameter INSIZE = 32
)(
    input        master_clk,
    input        rstn,         // 보드 버튼 리셋 (active low)
    input  [SIZE-1:0] in_dt,
    input        wt_valid,
    input        rd_ready,
    (* IOB = "TRUE" *) output rd_valid,
    (* IOB = "TRUE" *) output wt_ready
);

    wire clk_1, clk_2;
    wire locked;

    clk_wiz_0 cc (
        .clk_out1(clk_1),
        .clk_out2(clk_2),
        .reset(!rstn),
        .locked(locked),
        .clk_in1(master_clk)
    );

    // rclk = wclk = clk_1: 단일 클럭으로 ILA 파형 분석 단순화
    FWFT_FIFO aff0 (
        .rclk(clk_1),
        .wclk(clk_1),
        .rstn(rstn && locked),
        .in_dt(in_dt),
        .wt_valid(wt_valid),
        .rd_ready(rd_ready),
        .rd_valid(rd_valid),
        .wt_ready(wt_ready)
    );

endmodule
