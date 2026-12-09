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

  typedef enum logic [2:0] {
    S_IDLE  = 3'd0,
    S_START = 3'd1,
    S_WBIT  = 3'd2,
    S_WACK  = 3'd3,
    S_RBIT  = 3'd4,
    S_RACK  = 3'd5,
    S_STOP  = 3'd6
  } state_t;

  state_t      st;
  logic [15:0] prer;
  logic        en, ien;
  logic [7:0]  txr, rxr, sh;
  logic        iflag, al, tip, busy_q, rxack_q, held;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic [1:0]  q;
  logic [15:0] cnt;
  logic [2:0]  bitn;
  logic        ack_q;
  logic        prev_scl, prev_sda;
  logic        pat_scl, pat_sda;
  logic        active, hold, adv, arb_lost, start_det, stop_det;

  assign active    = (st != S_IDLE);
  assign hold      = active && pat_scl && !scl_i;
  assign adv       = active && !hold && (cnt == prer);
  assign start_det = scl_i && prev_scl && prev_sda && !sda_i;
  assign stop_det  = scl_i && prev_scl && !prev_sda && sda_i;
  assign arb_lost  = active &&
                     ( (adv && (q == 2'd2) &&
                        (((st == S_WBIT) && sh[7] && !sda_i) ||
                         ((st == S_RACK) && c_ack && !sda_i))) ||
                       (stop_det && (st != S_STOP)) );

  // Pattern of bus outputs for the current state and quarter
  always_comb begin
    pat_scl = 1'b1;
    pat_sda = 1'b1;
    case (st)
      S_START: begin
        pat_scl = (q == 2'd0) ? ~held : (q != 2'd3);
        pat_sda = (q == 2'd0) ? 1'b1 : ((q == 2'd1) ? held : 1'b0);
      end
      S_WBIT: begin
        pat_scl = (q == 2'd1) || (q == 2'd2);
        pat_sda = sh[7];
      end
      S_WACK: begin
        pat_scl = (q == 2'd1) || (q == 2'd2);
        pat_sda = 1'b1;
      end
      S_RBIT: begin
        pat_scl = (q == 2'd1) || (q == 2'd2);
        pat_sda = 1'b1;
      end
      S_RACK: begin
        pat_scl = (q == 2'd1) || (q == 2'd2);
        pat_sda = c_ack;
      end
      S_STOP: begin
        pat_scl = (q != 2'd0);
        pat_sda = (q >= 2'd2);
      end
      default: begin
        pat_scl = 1'b1;
        pat_sda = 1'b1;
      end
    endcase
  end

  assign ack_o = ack_q;
  always_comb begin
    inta_o = iflag & ien;
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      prer     <= 16'hFFFF;
      en       <= 1'b0;
      ien      <= 1'b0;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      sh       <= 8'h00;
      iflag    <= 1'b0;
      al       <= 1'b0;
      tip      <= 1'b0;
      busy_q   <= 1'b0;
      rxack_q  <= 1'b0;
      held     <= 1'b0;
      c_sta    <= 1'b0;
      c_sto    <= 1'b0;
      c_rd     <= 1'b0;
      c_wr     <= 1'b0;
      c_ack    <= 1'b0;
      st       <= S_IDLE;
      q        <= 2'd0;
      cnt      <= 16'd0;
      bitn     <= 3'd0;
      ack_q    <= 1'b0;
      dat_o    <= 8'h00;
      scl_o    <= 1'b1;
      sda_o    <= 1'b1;
      prev_scl <= 1'b1;
      prev_sda <= 1'b1;
    end else begin
      prev_scl <= scl_i;
      prev_sda <= sda_i;
      ack_q    <= 1'b0;

      // BUSY tracking from bus START/STOP conditions
      if (start_det)
        busy_q <= 1'b1;
      else if (stop_det)
        busy_q <= 1'b0;

      // Register access
      if (cyc_i && stb_i && !ack_q) begin
        ack_q <= 1'b1;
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
              if (dat_i[0])
                iflag <= 1'b0;
              if (en && (st == S_IDLE) && (dat_i[5] || dat_i[4] || dat_i[6])) begin
                c_sta <= dat_i[7];
                c_sto <= dat_i[6];
                c_rd  <= dat_i[5];
                c_wr  <= dat_i[4];
                c_ack <= dat_i[3];
                q     <= 2'd0;
                cnt   <= 16'd0;
                bitn  <= 3'd0;
                tip   <= 1'b1;
                sh    <= txr;
                if (dat_i[7])
                  al <= 1'b0;
                if (dat_i[7])
                  st <= S_START;
                else if (dat_i[4])
                  st <= S_WBIT;
                else if (dat_i[5])
                  st <= S_RBIT;
                else
                  st <= S_STOP;
              end
            end
            default: ;
          endcase
        end else begin
          case (adr_i)
            3'd0:    dat_o <= prer[7:0];
            3'd1:    dat_o <= prer[15:8];
            3'd2:    dat_o <= {en, ien, 6'b000000};
            3'd3:    dat_o <= rxr;
            3'd4:    dat_o <= {rxack_q, busy_q, al, 3'b000, tip, iflag};
            default: dat_o <= 8'h00;
          endcase
        end
      end

      // Bus engine (placed after bus access so that completion wins over IACK)
      if (arb_lost) begin
        al     <= 1'b1;
        iflag  <= 1'b1;
        tip    <= 1'b0;
        st     <= S_IDLE;
        held   <= 1'b0;
        q      <= 2'd0;
        cnt    <= 16'd0;
        scl_o  <= 1'b1;
        sda_o  <= 1'b1;
      end else if (active) begin
        scl_o <= pat_scl;
        sda_o <= pat_sda;
        if (hold) begin
          // clock stretched by slave: hold quarter timer
        end else if (adv) begin
          cnt <= 16'd0;
          q   <= q + 2'd1;
          // sampling at end of quarter 2 (clock high)
          if (q == 2'd2) begin
            if (st == S_WACK)
              rxack_q <= sda_i;
            if (st == S_RBIT)
              rxr <= {rxr[6:0], sda_i};
          end
          // slot transitions at end of quarter 3
          if (q == 2'd3) begin
            case (st)
              S_START: begin
                if (c_wr) begin
                  st   <= S_WBIT;
                  bitn <= 3'd0;
                end else if (c_rd) begin
                  st   <= S_RBIT;
                  bitn <= 3'd0;
                end else if (c_sto) begin
                  st <= S_STOP;
                end else begin
                  st    <= S_IDLE;
                  held  <= 1'b1;
                  tip   <= 1'b0;
                  iflag <= 1'b1;
                end
              end
              S_WBIT: begin
                sh <= {sh[6:0], 1'b0};
                if (bitn == 3'd7) begin
                  st <= S_WACK;
                end else begin
                  bitn <= bitn + 3'd1;
                end
              end
              S_WACK: begin
                if (c_rd) begin
                  st   <= S_RBIT;
                  bitn <= 3'd0;
                end else if (c_sto) begin
                  st <= S_STOP;
                end else begin
                  st    <= S_IDLE;
                  held  <= 1'b1;
                  tip   <= 1'b0;
                  iflag <= 1'b1;
                end
              end
              S_RBIT: begin
                if (bitn == 3'd7) begin
                  st <= S_RACK;
                end else begin
                  bitn <= bitn + 3'd1;
                end
              end
              S_RACK: begin
                if (c_sto) begin
                  st <= S_STOP;
                end else begin
                  st    <= S_IDLE;
                  held  <= 1'b1;
                  tip   <= 1'b0;
                  iflag <= 1'b1;
                end
              end
              S_STOP: begin
                st    <= S_IDLE;
                held  <= 1'b0;
                tip   <= 1'b0;
                iflag <= 1'b1;
              end
              default: st <= S_IDLE;
            endcase
          end
        end else begin
          cnt <= cnt + 16'd1;
        end
      end
    end
  end

endmodule
