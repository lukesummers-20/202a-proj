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

  typedef enum logic [1:0] {E_IDLE = 2'd0, E_START = 2'd1, E_BIT = 2'd2, E_STOP = 2'd3} est_t;

  est_t        est;
  logic [1:0]  q;          // quarter index within a slot (each quarter = P clk cycles)
  logic [15:0] cnt;        // quarter timer
  logic [3:0]  bitcnt;     // 0..7 data bits, 8 = ninth (ack) bit
  logic [15:0] prer;
  logic [7:0]  ctr;
  logic [7:0]  txr;
  logic [7:0]  rxr;
  logic [7:0]  sh;         // transmit shift register
  logic        cmd_sta, cmd_sto, cmd_rd, cmd_wr, cmd_ack;
  logic        rxack, busy, al, tip, if_flag_q, bus_held, sda_prev;

  logic       access, wr_acc, cr_wr, cmd_accept;
  logic       busstart, busstop, al_bit, al_stop, al_ev;
  logic [7:0] rd_mux;

  always_comb begin
    access     = cyc_i & stb_i & ~ack_o;
    wr_acc     = access & we_i;
    cr_wr      = wr_acc & (adr_i == 3'd4);
    cmd_accept = cr_wr & ctr[7] & (est == E_IDLE) & (dat_i[6] | dat_i[5] | dat_i[4]);
    busstart   = scl_i & sda_prev & ~sda_i;
    busstop    = scl_i & ~sda_prev & sda_i;
    al_bit     = (est == E_BIT) && (q == 2'd2) && sda_o && ~sda_i &&
                 ((cmd_wr && (bitcnt < 4'd8)) || (cmd_rd && cmd_ack && (bitcnt == 4'd8)));
    al_stop    = ((est == E_START) || (est == E_BIT)) && busstop;
    al_ev      = al_bit | al_stop;

    case (adr_i)
      3'd0:    rd_mux = prer[7:0];
      3'd1:    rd_mux = prer[15:8];
      3'd2:    rd_mux = ctr;
      3'd3:    rd_mux = rxr;
      3'd4:    rd_mux = {rxack, busy, al, 3'b000, tip, if_flag_q};
      default: rd_mux = 8'h00;
    endcase
  end

  always_comb begin
    inta_o = if_flag_q & ctr[6];
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      prer      <= 16'hFFFF;
      ctr       <= 8'h00;
      txr       <= 8'h00;
      rxr       <= 8'h00;
      sh        <= 8'h00;
      cmd_sta   <= 1'b0;
      cmd_sto   <= 1'b0;
      cmd_rd    <= 1'b0;
      cmd_wr    <= 1'b0;
      cmd_ack   <= 1'b0;
      rxack     <= 1'b0;
      busy      <= 1'b0;
      al        <= 1'b0;
      tip       <= 1'b0;
      if_flag_q       <= 1'b0;
      bus_held  <= 1'b0;
      sda_prev  <= 1'b1;
      est       <= E_IDLE;
      q         <= 2'd0;
      cnt       <= 16'd0;
      bitcnt    <= 4'd0;
      scl_o     <= 1'b1;
      sda_o     <= 1'b1;
      ack_o     <= 1'b0;
      dat_o     <= 8'h00;
    end else begin
      // ---------------- register bus ----------------
      ack_o    <= access;
      sda_prev <= sda_i;
      if (access) dat_o <= rd_mux;

      if (wr_acc) begin
        case (adr_i)
          3'd0: prer[7:0]  <= dat_i;
          3'd1: prer[15:8] <= dat_i;
          3'd2: ctr        <= {dat_i[7:6], 6'd0};
          3'd3: txr        <= dat_i;
          default: ;
        endcase
      end

      // ---------------- status bits ----------------
      if (busstart)     busy <= 1'b1;
      else if (busstop) busy <= 1'b0;

      if (cr_wr && dat_i[0]) if_flag_q <= 1'b0;      // IACK
      if (cr_wr && dat_i[7]) al  <= 1'b0;      // command with STA clears AL

      // ---------------- command engine ----------------
      if (cmd_accept) begin
        cmd_sta  <= dat_i[7];
        cmd_sto  <= dat_i[6];
        cmd_rd   <= dat_i[5];
        cmd_wr   <= dat_i[4];
        cmd_ack  <= dat_i[3];
        sh       <= txr;
        bitcnt   <= 4'd0;
        tip      <= dat_i[5] | dat_i[4];
        q        <= 2'd0;
        cnt      <= prer;
        if (dat_i[7])              est <= E_START;
        else if (dat_i[5] | dat_i[4]) est <= E_BIT;
        else                        est <= E_STOP;
      end else if (est != E_IDLE) begin
        // output registers for the current state and quarter
        case (est)
          E_START: begin
            case (q)
              2'd0:    begin scl_o <= ~bus_held; sda_o <= 1'b1; end
              2'd1:    begin scl_o <= 1'b1;      sda_o <= 1'b1; end
              2'd2:    begin scl_o <= 1'b1;      sda_o <= 1'b0; end
              default: begin scl_o <= 1'b0;      sda_o <= 1'b0; end
            endcase
          end
          E_BIT: begin
            scl_o <= (q == 2'd0 || q == 2'd3) ? 1'b0 : 1'b1;
            if (cmd_wr) sda_o <= (bitcnt < 4'd8) ? sh[7] : 1'b1;
            else        sda_o <= (bitcnt < 4'd8) ? 1'b1 : cmd_ack;
          end
          E_STOP: begin
            case (q)
              2'd0:    begin scl_o <= 1'b0; sda_o <= 1'b0; end
              2'd1,
              2'd2:    begin scl_o <= 1'b1; sda_o <= 1'b0; end
              default: begin scl_o <= 1'b1; sda_o <= 1'b1; end
            endcase
          end
          default: ;
        endcase

        // quarter timing (stretch hold in Q1 until scl_i is high)
        if (q == 2'd1 && !scl_i) begin
          // hold: clock stretched by slave
        end else if (cnt != 16'd0) begin
          cnt <= cnt - 16'd1;
        end else begin
          cnt <= prer;
          // sampling at end of Q2 (clock high)
          if (q == 2'd2) begin
            if (est == E_BIT && cmd_rd && (bitcnt < 4'd8))
              rxr <= {rxr[6:0], sda_i};
            if (est == E_BIT && cmd_wr && (bitcnt == 4'd8))
              rxack <= sda_i;
          end
          if (q != 2'd3) begin
            q <= q + 2'd1;
          end else begin
            q <= 2'd0;
            case (est)
              E_START: begin
                bus_held <= 1'b1;
                if (cmd_rd | cmd_wr)  est <= E_BIT;
                else if (cmd_sto)     est <= E_STOP;
                else begin
                  est <= E_IDLE;
                  tip <= 1'b0;
                  if_flag_q <= 1'b1;
                end
              end
              E_BIT: begin
                if (bitcnt == 4'd8) begin
                  bitcnt <= 4'd0;
                  if (cmd_sto) est <= E_STOP;
                  else begin
                    est <= E_IDLE;
                    tip <= 1'b0;
                    if_flag_q <= 1'b1;
                  end
                end else begin
                  bitcnt <= bitcnt + 4'd1;
                  if (cmd_wr) sh <= {sh[6:0], 1'b0};
                end
              end
              E_STOP: begin
                bus_held <= 1'b0;
                est      <= E_IDLE;
                tip      <= 1'b0;
                if_flag_q      <= 1'b1;
              end
              default: ;
            endcase
          end
        end
      end

      // arbitration lost: release lines, abandon command (highest priority)
      if (al_ev) begin
        est      <= E_IDLE;
        scl_o    <= 1'b1;
        sda_o    <= 1'b1;
        al       <= 1'b1;
        if_flag_q      <= 1'b1;
        tip      <= 1'b0;
        bus_held <= 1'b0;
        q        <= 2'd0;
      end
    end
  end

endmodule
