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

  typedef enum logic [2:0] {S_IDLE, S_START, S_WR, S_RD, S_ACKN, S_ACKT, S_STOP} state_t;

  state_t      st;
  logic [1:0]  q;
  logic [2:0]  bitn;
  logic [7:0]  txr, rxr, tsr, ctr;
  logic [15:0] prer, pcnt;
  logic        iflag, al, busy, rxack, held, tip;
  logic        c_sto, c_rd, c_wr, c_ack;
  logic        prev_scl, prev_sda;
  logic        acc, pend, can_adv, adv, start_det, stop_det, wlose, lose, cmd_go;
  logic [7:0]  rd_val;

  always_comb begin
    acc       = cyc_i & stb_i & ~ack_o;
    pend      = (pcnt == prer);
    can_adv   = pend & ((q != 2'd1) | scl_i);
    adv       = (st != S_IDLE) & can_adv;
    start_det = scl_i & prev_sda & ~sda_i;
    stop_det  = scl_i & ~prev_sda & sda_i;
    wlose     = adv & (q == 2'd2) & ~sda_i &
                (((st == S_WR) & tsr[7]) | ((st == S_ACKT) & c_ack));
    lose      = wlose | (stop_det & (st != S_IDLE) & (st != S_STOP));
    cmd_go    = acc & we_i & (adr_i == 3'd4) & ctr[7] & (st == S_IDLE) &
                (dat_i[4] | dat_i[5] | dat_i[6]);
    tip       = (st != S_IDLE);
    inta_o    = iflag & ctr[6];
    case (adr_i)
      3'd0:    rd_val = prer[7:0];
      3'd1:    rd_val = prer[15:8];
      3'd2:    rd_val = ctr;
      3'd3:    rd_val = rxr;
      3'd4:    rd_val = {rxack, busy, al, 3'b000, tip, iflag};
      default: rd_val = 8'h00;
    endcase
  end

  // bus outputs, combinational from state
  always_comb begin
    scl_o = 1'b1;
    sda_o = 1'b1;
    case (st)
      S_IDLE: begin
        scl_o = ~held;
        sda_o = 1'b1;
      end
      S_START: begin
        scl_o = (q == 2'd1) | (q == 2'd2);
        sda_o = ((q == 2'd2) | (q == 2'd3)) ? 1'b0 : 1'b1;
      end
      S_WR: begin
        scl_o = (q == 2'd1) | (q == 2'd2);
        sda_o = tsr[7];
      end
      S_RD, S_ACKN: begin
        scl_o = (q == 2'd1) | (q == 2'd2);
        sda_o = 1'b1;
      end
      S_ACKT: begin
        scl_o = (q == 2'd1) | (q == 2'd2);
        sda_o = c_ack;
      end
      S_STOP: begin
        scl_o = (q != 2'd0);
        sda_o = ((q == 2'd0) | (q == 2'd1)) ? 1'b0 : 1'b1;
      end
      default: begin
        scl_o = 1'b1;
        sda_o = 1'b1;
      end
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      st      <= S_IDLE;
      q       <= 2'd0;
      bitn    <= 3'd0;
      txr     <= 8'h00;
      rxr     <= 8'h00;
      tsr     <= 8'h00;
      ctr     <= 8'h00;
      prer    <= 16'hFFFF;
      pcnt    <= 16'd0;
      iflag   <= 1'b0;
      al      <= 1'b0;
      busy    <= 1'b0;
      rxack   <= 1'b0;
      held    <= 1'b0;
      c_sto   <= 1'b0;
      c_rd    <= 1'b0;
      c_wr    <= 1'b0;
      c_ack   <= 1'b0;
      prev_scl <= 1'b1;
      prev_sda <= 1'b1;
      ack_o   <= 1'b0;
      dat_o   <= 8'h00;
    end else begin
      ack_o    <= acc;
      prev_scl <= scl_i;
      prev_sda <= sda_i;

      if (acc) dat_o <= rd_val;

      if (acc & we_i) begin
        case (adr_i)
          3'd0: prer[7:0]  <= dat_i;
          3'd1: prer[15:8] <= dat_i;
          3'd2: ctr        <= {dat_i[7:6], 6'b000000};
          3'd3: txr        <= dat_i;
          default: ;
        endcase
      end

      if (start_det)     busy <= 1'b1;
      else if (stop_det) busy <= 1'b0;

      // IACK clears IF (placed before completion/arbitration updates so those win)
      if (acc & we_i & (adr_i == 3'd4) & dat_i[0]) iflag <= 1'b0;

      if (cmd_go) begin
        c_sto <= dat_i[6];
        c_rd  <= dat_i[5];
        c_wr  <= dat_i[4];
        c_ack <= dat_i[3];
        if (dat_i[7]) al <= 1'b0;
        tsr   <= txr;
        bitn  <= 3'd7;
        if (dat_i[7]) begin
          st <= S_START;
          q  <= held ? 2'd0 : 2'd1;
        end else if (dat_i[4]) begin
          st <= S_WR;
          q  <= 2'd0;
        end else if (dat_i[5]) begin
          st <= S_RD;
          q  <= 2'd0;
        end else begin
          st <= S_STOP;
          q  <= 2'd0;
        end
      end else if (lose) begin
        al   <= 1'b1;
        iflag <= 1'b1;
        st   <= S_IDLE;
        held <= 1'b0;
        q    <= 2'd0;
      end else if (adv) begin
        case (st)
          S_START: begin
            if (q == 2'd3) begin
              q <= 2'd0;
              if (c_wr)      st <= S_WR;
              else if (c_rd) st <= S_RD;
              else           st <= S_STOP;
            end else begin
              q <= q + 2'd1;
            end
          end
          S_WR: begin
            if (q == 2'd3) begin
              q   <= 2'd0;
              tsr <= {tsr[6:0], 1'b0};
              if (bitn == 3'd0) st <= S_ACKN;
              else              bitn <= bitn - 3'd1;
            end else begin
              q <= q + 2'd1;
            end
          end
          S_ACKN: begin
            if (q == 2'd3) begin
              q <= 2'd0;
              if (c_sto) st <= S_STOP;
              else begin
                st    <= S_IDLE;
                held  <= 1'b1;
                iflag <= 1'b1;
              end
            end else begin
              q <= q + 2'd1;
              if (q == 2'd2) rxack <= sda_i;
            end
          end
          S_RD: begin
            if (q == 2'd3) begin
              q <= 2'd0;
              if (bitn == 3'd0) st <= S_ACKT;
              else              bitn <= bitn - 3'd1;
            end else begin
              q <= q + 2'd1;
              if (q == 2'd2) rxr <= {rxr[6:0], sda_i};
            end
          end
          S_ACKT: begin
            if (q == 2'd3) begin
              q <= 2'd0;
              if (c_sto) st <= S_STOP;
              else begin
                st    <= S_IDLE;
                held  <= 1'b1;
                iflag <= 1'b1;
              end
            end else begin
              q <= q + 2'd1;
            end
          end
          S_STOP: begin
            if (q == 2'd3) begin
              q     <= 2'd0;
              st    <= S_IDLE;
              held  <= 1'b0;
              iflag <= 1'b1;
            end else begin
              q <= q + 2'd1;
            end
          end
          default: begin
            st <= S_IDLE;
            q  <= 2'd0;
          end
        endcase
      end

      // prescaler: each phase lasts exactly PRER+1 clk cycles
      if (st == S_IDLE || adv || lose || cmd_go || (q == 2'd1 && !scl_i)) pcnt <= 16'd0;
      else if (!pend)                            pcnt <= pcnt + 16'd1;
    end
  end

endmodule
