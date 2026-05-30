`timescale 1ns / 1ps
//==============================================================================
// 모듈명 : axis_fifo_wrapper
// 기  능 : FWFT_FIFO_bit을 AXI-Stream 인터페이스로 감싸는 래퍼.
//          내부에 카운터 기반 데이터 생성기를 포함하여 FPGA 실보드에서
//          ILA로 FIFO 동작을 독립적으로 검증할 수 있는 자가 완결 테스트 구조.
//
// 데이터 흐름:
//   내부 카운터(cnt) → FWFT_FIFO_bit(wclk/rclk 이종 클럭) → m_axis_tvalid/tready
//
// 클럭:
//   clk_wiz_0으로 wclk(s_axis_aclk)와 rclk(m_axis_aclk) 독립 생성.
//   두 클럭 주파수를 다르게 설정하여 비동기 FIFO 동작 검증 가능.
//
// ILA 프로브 (mark_debug="true"):
//   s_axis_tready: 쓰기 가능 상태 확인
//   m_axis_tvalid: 읽기 유효 상태 확인
//   cnt, c_valid:  데이터 생성기 동작 확인
//==============================================================================

module axis_fifo_wrapper
#(
    parameter SIZE   = 8,
    parameter INSIZE = 32
)(
    input wire wz_clk,          // 보드 입력 클럭 (clk_wiz_0 입력)
    input wire s_axis_aresetn,  // 리셋 (active low)

    // AXI-Stream Slave (입력)
    input  wire [SIZE-1:0] s_axis_tdata,
    input  wire            s_axis_tvalid,
    (* mark_debug="true" *) output wire s_axis_tready,

    // AXI-Stream Master (출력)
    (* mark_debug="true" *) output wire m_axis_tvalid,
    (* mark_debug="true" *) input  wire m_axis_tready
);

    wire s_axis_aclk, m_axis_aclk;
    wire locked;  // PLL 안정화 완료 신호

    // 쓰기/읽기 클럭 독립 생성 (주파수는 clk_wiz_0 설정에 따름)
    clk_wiz_0 cc (
        .clk_out1(s_axis_aclk),
        .clk_out2(m_axis_aclk),
        .reset(!s_axis_aresetn),
        .locked(locked),
        .clk_in1(wz_clk)
    );

    // --- 내부 데이터 생성기 (카운터) ---
    // 외부 s_axis_tdata 없이도 독립 동작 가능한 자가 테스트용 카운터
    (* mark_debug="true" *) reg [SIZE-1:0] cnt;
    (* mark_debug="true" *) reg c_valid = 0;

    always@(posedge s_axis_aclk)begin
        if(!s_axis_aresetn || !locked)begin
            cnt     <= 0;
            c_valid <= 1;  // 리셋 해제 직후 즉시 유효 데이터 공급 시작
        end else begin
            if(s_axis_tready)begin  // FIFO가 받을 수 있을 때만 카운터 증가
                cnt     <= cnt + 1;
                c_valid <= 1;
            end
            else c_valid <= 0;
        end
    end

    FWFT_FIFO_bit #(.SIZE(SIZE), .INSIZE(INSIZE)) ff0 (
        .wclk(s_axis_aclk),
        .rclk(m_axis_aclk),
        .rstn(s_axis_aresetn && locked),
        .in_dt(cnt),
        .wt_valid(c_valid),
        .wt_ready(s_axis_tready),
        .rd_valid(m_axis_tvalid),
        .rd_ready(m_axis_tready)
    );

endmodule
