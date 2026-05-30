`timescale 1ns / 1ps
//==============================================================================
// 모듈명 : tb (FWFT_FIFO 검증 테스트벤치)
// 기  능 : FWFT_FIFO의 데이터 무결성 및 순서 보존을 검증한다.
//
// 클럭 설정:
//   rclk: 60ns 주기 (≈16.7MHz) - 느린 소비자 클럭
//   wclk: 10ns 주기 (100MHz)   - 빠른 생산자 클럭
//   → 비대칭 클럭으로 비동기 FIFO의 Full/Empty 경계 조건 집중 검증
//
// 테스트 시나리오 (TEST4: 동시 읽기/쓰기 랜덤 테스트):
//   Thread 1 (Write): 300사이클 동안 랜덤 wt_valid, 랜덤 데이터로 쓰기.
//                     실제 FIFO에 기록된 데이터를 expected_data_q에 순서대로 저장.
//   Thread 2 (Read):  랜덤 rd_ready로 읽기. 읽힌 데이터를 expected_data_q와 비교.
//                     데이터 불일치 시 [ERR] 출력 및 error 카운터 증가.
//   Thread 3 (Watchdog): 타임아웃 감시. 무한 대기 방지.
//
// 검증 항목:
//   - FWFT 동작: rd_valid 시 ot_dt가 즉시 유효한지 확인
//   - 데이터 순서 보존: 기록 순서와 읽기 순서 일치 여부
//   - 비대칭 클럭 동작: rclk << wclk 조건에서 backpressure 정상 동작
//==============================================================================

module tb;

  parameter SIZE  = 8;
  parameter INSIZE = 32;

  reg  rclk, wclk, rstn;
  reg  wt_valid, rd_ready;
  wire rd_valid, wt_ready;
  int  idx, jdx;
  reg  [SIZE-1:0]  in_dt;
  wire [INSIZE-1:0] ot_dt;
  reg  [INSIZE-1:0] queue [0:255];
  reg  [SIZE:0]    error;
  int  cnt;
  reg  [INSIZE-1:0] temp;

  int  expected_data_q[$];  // 기록 순서 추적용 동적 큐
  reg  write_done;

  FWFT_FIFO wfifo0 (
    .rclk(rclk),     .wclk(wclk),     .rstn(rstn),
    .in_dt(in_dt),   .wt_valid(wt_valid),
    .rd_ready(rd_ready),
    .rd_valid(rd_valid), .wt_ready(wt_ready),
    .reg0(ot_dt)
  );

  // rclk: 느린 소비자 (60ns), wclk: 빠른 생산자 (10ns)
  always #30 rclk = ~rclk;
  always #5  wclk = ~wclk;

  initial begin
    $dumpfile("dump.vcd");
    $dumpvars(0, tb);

    rstn = 0; rclk = 0; wclk = 0;
    wt_valid = 0; rd_ready = 0;
    idx = 0; jdx = 0; cnt = 0; error = 0; write_done = 0;
    #100;
    rstn = 1;

    $display("TEST4 : Simultaneous Random Read/Write");
    rstn = 0;
    wt_valid = 0; rd_ready = 0;
    for(int i=0; i<256; i=i+1) queue[i] = 0;
    error = 0; idx = 0; jdx = 0;
    #100;
    rstn = 1;

    fork
      // [Thread 1] 랜덤 쓰기: wt_valid와 데이터를 랜덤하게 인가
      begin
        repeat(300) begin
          @(posedge wclk);
          wt_valid <= $urandom_range(0, 1);
          in_dt    <= $urandom_range(0, 255);
          #1;
          // FIFO에 실제로 기록된 데이터만 expected_data_q에 추가
          if(wfifo0.wt_valid_in && wt_ready) begin
            expected_data_q.push_back(wfifo0.in_dt_in);
            idx = idx + 1;
          end
        end
        wt_valid <= 0;
        #500000;  // 읽기 Thread가 큐를 모두 소진할 때까지 대기
        write_done = 1;
      end

      // [Thread 2] 랜덤 읽기 + 데이터 순서 비교
      begin
        forever begin
          @(posedge rclk);
          rd_ready = $urandom_range(0, 1);
          #1;
          if(rd_ready && rd_valid) begin
            if(expected_data_q.size() > 0) begin
              automatic int exp = expected_data_q.pop_front();
              if(ot_dt !== exp) begin
                $display("[ERR][%4d] | Expected: %h  Got: %h", jdx, exp, ot_dt);
                error++;
              end
              jdx = jdx + 1;
            end
          end
          // 쓰기 완료 + 큐가 비면 정상 종료
          if(write_done && expected_data_q.size() == 0) break;
        end
      end

      // [Thread 3] Watchdog: 시뮬레이션 무한루프 방지
      begin
        #100000;
        $display("[FATAL] Simulation Timeout!");
      end
    join_any
    disable fork;

    $display("Result | Written: %0d  Read: %0d  Errors: %0d", idx, jdx, error);
    #100;
    $finish;
  end

endmodule
