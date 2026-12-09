module i2c_master (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       cyc_i,   // bus cycle valid
    input  logic       stb_i,   // bus strobe
    input  logic       we_i,    // 1 = write, 0 = read
    input  logic [2:0] adr_i,   // register address
    input  logic [7:0] dat_i,   // write data
    output logic [7:0] dat_o,   // read data
    output logic       ack_o,   // bus acknowledge
    output logic       inta_o,  // interrupt request
    input  logic       scl_i,   // I2C clock line as seen on the bus
    output logic       scl_o,   // 0 = this device pulls the clock line low, 1 = released
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o    // 0 = this device pulls the data line low, 1 = released
);

  typedef enum logic [3:0] {
    S_IDLE, S_REP, S_SHI, S_SSDA, S_SSCL, S_PRE,
    S_Q0, S_Q1, S_Q2, S_Q3, S_PLO, S_PHI, S_PSTOP
  } state_t;

  state_t      state;
  logic [15:0] prer;
  logic [15:0] cnt;
  logic [7:0]  txr, rxr, sh;
  logic [3:0]  bitn;
  logic        en, ien, c_sto, c_rd, c_wr, c_ack;
  logic        held, tip, al, if_flag, busy, rxack, prev_scl, prev_sda;
  logic        hold, done, cur_bit, nxt_bit, drive_one;
  logic        start_det, stop_det, bus_cmd, arb_lost;

  // value of the data line for bit index n of the current byte (8 = ninth/ack bit)
  function automatic logic bitval(input logic [3:0] n, input logic wr,
                                  input logic rd, input logic ack,
                                  input logic [7:0] data);
    if (n == 4'd8) bitval = rd ? ack : 1'b1;
    else           bitval = wr ? data[~n[2:0]] : 1'b1;
  endfunction

  always_comb begin
    hold      = scl_o & ~scl_i;
    done      = (cnt == prer) & ~hold;
    cur_bit   = bitval(bitn, c_wr, c_rd, c_ack, txr);
    nxt_bit   = bitval(bitn + 4'd1, c_wr, c_rd, c_ack, txr);
    drive_one = (bitn == 4'd8) ? (c_rd & c_ack) : (c_wr & cur_bit);
    start_det = prev_scl & scl_i & prev_sda & ~sda_i;
    stop_det  = prev_scl & scl_i & ~prev_sda & sda_i;
    bus_cmd   = (state != S_IDLE) && (state != S_PLO) &&
                (state != S_PHI) && (state != S_PSTOP);
    arb_lost  = ((state == S_Q2) && done && drive_one && ~sda_i) ||
                (bus_cmd && stop_det);
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      state   <= S_IDLE;
      prer    <= 16'hFFFF;
      cnt     <= 16'd0;
      txr     <= 8'd0;
      rxr     <= 8'd0;
      sh      <= 8'd0;
      bitn    <= 4'd0;
      en      <= 1'b0;
      ien     <= 1'b0;
      c_sto   <= 1'b0;
      c_rd    <= 1'b0;
      c_wr    <= 1'b0;
      c_ack   <= 1'b0;
      held    <= 1'b0;
      tip     <= 1'b0;
      al      <= 1'b0;
      if_flag <= 1'b0;
      busy    <= 1'b0;
      rxack   <= 1'b0;
      prev_scl <= 1'b1;
      prev_sda <= 1'b1;
      scl_o   <= 1'b1;
      sda_o   <= 1'b1;
      ack_o   <= 1'b0;
      dat_o   <= 8'd0;
      inta_o  <= 1'b0;
    end else begin
      ack_o    <= 1'b0;
      prev_scl <= scl_i;
      prev_sda <= sda_i;
      inta_o   <= if_flag & ien;
      if (start_det)     busy <= 1'b1;
      else if (stop_det) busy <= 1'b0;

      // register bus access
      if (cyc_i && stb_i && !ack_o) begin
        ack_o <= 1'b1;
        case (adr_i)
          3'd0: dat_o <= prer[7:0];
          3'd1: dat_o <= prer[15:8];
          3'd2: dat_o <= {en, ien, 6'd0};
          3'd3: dat_o <= rxr;
          3'd4: dat_o <= {rxack, busy, al, 3'd0, tip, if_flag};
          default: dat_o <= 8'd0;
        endcase
        if (we_i) begin
          case (adr_i)
            3'd0: prer[7:0]  <= dat_i;
            3'd1: prer[15:8] <= dat_i;
            3'd2: begin
              en  <= dat_i[7];
              ien <= dat_i[6];
            end
            3'd3: txr <= dat_i;
            3'd4: begin
              if (dat_i[0]) if_flag <= 1'b0;
              if (en && (state == S_IDLE) &&
                  (dat_i[7] | dat_i[6] | dat_i[5] | dat_i[4])) begin
                c_sto <= dat_i[6];
                c_rd  <= dat_i[5];
                c_wr  <= dat_i[4];
                c_ack <= dat_i[3];
                if (dat_i[7]) al <= 1'b0;
                if (dat_i[5] | dat_i[4]) tip <= 1'b1;
                bitn  <= 4'd0;
                if (dat_i[7])
                  state <= held ? S_REP : S_SHI;
                else if (dat_i[5] | dat_i[4])
                  state <= S_PRE;
                else
                  state <= S_PLO;
              end
            end
            default: ;
          endcase
        end
      end

      // arbitration loss overrides everything
      if (arb_lost) begin
        state   <= S_IDLE;
        scl_o   <= 1'b1;
        sda_o   <= 1'b1;
        al      <= 1'b1;
        if_flag <= 1'b1;
        tip     <= 1'b0;
        held    <= 1'b0;
      end else begin
        case (state)
          S_IDLE: ;
          S_REP: begin
            scl_o <= 1'b0;
            sda_o <= 1'b1;
            if (done) state <= S_SHI;
          end
          S_SHI: begin
            scl_o <= 1'b1;
            sda_o <= 1'b1;
            if (done) state <= S_SSDA;
          end
          S_SSDA: begin
            scl_o <= 1'b1;
            sda_o <= 1'b0;
            held  <= 1'b1;
            if (done) state <= S_SSCL;
          end
          S_SSCL: begin
            scl_o <= 1'b0;
            sda_o <= 1'b0;
            if (done) begin
              state <= S_Q0;
              sda_o <= cur_bit;
            end
          end
          S_PRE: begin
            scl_o <= 1'b0;
            sda_o <= cur_bit;
            if (done) state <= S_Q0;
          end
          S_Q0: begin
            scl_o <= 1'b0;
            if (done) state <= S_Q1;
          end
          S_Q1: begin
            scl_o <= 1'b1;
            if (done) state <= S_Q2;
          end
          S_Q2: begin
            scl_o <= 1'b1;
            if (done) begin
              state <= S_Q3;
              if (bitn != 4'd8 && c_rd) sh <= {sh[6:0], sda_i};
              if (bitn == 4'd8 && c_wr) rxack <= sda_i;
            end
          end
          S_Q3: begin
            scl_o <= 1'b0;
            if (done) begin
              if (bitn == 4'd8) begin
                if (c_rd) rxr <= sh;
                if (c_sto) begin
                  state <= S_PLO;
                end else begin
                  state   <= S_IDLE;
                  if_flag <= 1'b1;
                  tip     <= 1'b0;
                end
              end else begin
                bitn  <= bitn + 4'd1;
                sda_o <= nxt_bit;
                state <= S_Q0;
              end
            end
          end
          S_PLO: begin
            scl_o <= 1'b0;
            sda_o <= 1'b0;
            if (done) state <= S_PHI;
          end
          S_PHI: begin
            scl_o <= 1'b1;
            sda_o <= 1'b0;
            if (done) state <= S_PSTOP;
          end
          S_PSTOP: begin
            scl_o <= 1'b1;
            sda_o <= 1'b1;
            if (done) begin
              state   <= S_IDLE;
              if_flag <= 1'b1;
              tip     <= 1'b0;
              held    <= 1'b0;
            end
          end
          default: state <= S_IDLE;
        endcase
      end

      // phase counter
      if (arb_lost || state == S_IDLE)
        cnt <= 16'd0;
      else
        cnt <= done ? 16'd0 : (hold ? cnt : cnt + 16'd1);
    end
  end

endmodule
