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

  // Command sequencer states
  typedef enum logic [2:0] {
    S_IDLE  = 3'd0,
    S_START = 3'd1,
    S_TX    = 3'd2,
    S_RX    = 3'd3,
    S_ACKRX = 3'd4,
    S_ACKTX = 3'd5,
    S_STOP  = 3'd6
  } state_t;

  state_t      st;
  logic [15:0] prer;
  logic        en, ien;
  logic [7:0]  txr, rxr, sh;
  logic        rxack, busy, al, tip, iflag;
  logic [2:0]  bitcnt;
  logic [1:0]  q;          // quarter-phase within a slot (P clk cycles each)
  logic [15:0] cnt;        // clk cycles within quarter
  logic        idle_scl, idle_sda;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic        sda_q;

  logic acc, cr_wr, iack_wr, cmd_acc;
  logic pause, tick_ok;
  logic fin_ack, fin_stop, fin;
  logic al_cond, stop_det, al_now;

  // Output drive (combinational from registered state)
  always_comb begin
    scl_o = idle_scl;
    sda_o = idle_sda;
    case (st)
      S_START: begin
        scl_o = q[1];
        sda_o = ~(q[1] & q[0]);
      end
      S_TX: begin
        scl_o = q[1];
        sda_o = sh[7];
      end
      S_RX: begin
        scl_o = q[1];
        sda_o = 1'b1;
      end
      S_ACKRX: begin
        scl_o = q[1];
        sda_o = 1'b1;
      end
      S_ACKTX: begin
        scl_o = q[1];
        sda_o = c_ack;
      end
      S_STOP: begin
        scl_o = q[1];
        sda_o = q[1] & q[0];
      end
      default: ;
    endcase
  end

  always_comb begin
    inta_o = iflag & ien;
  end

  // Control decode
  always_comb begin
    acc       = cyc_i & stb_i & ~ack_o;
    cr_wr     = acc & we_i & (adr_i == 3'd4);
    iack_wr   = cr_wr & dat_i[0];
    cmd_acc   = cr_wr & en & (dat_i[5] | dat_i[4] | dat_i[6]) & (st == S_IDLE);
    // clock stretching: hold counter while we release SCL but the bus is low
    pause     = (st != S_IDLE) & scl_o & ~scl_i;
    tick_ok   = (st != S_IDLE) & ~pause & (cnt == prer);
    fin_ack   = tick_ok & (q == 2'd3) & ((st == S_ACKRX) | (st == S_ACKTX)) & ~c_sto;
    fin_stop  = tick_ok & (q == 2'd3) & (st == S_STOP);
    fin       = fin_ack | fin_stop;
    // arbitration: we release SDA to 1 during high phase but bus is low
    al_cond   = q[1] & scl_i & ~sda_i &
                (((st == S_TX) & sh[7]) | ((st == S_ACKTX) & c_ack));
    // unexpected STOP on bus while we are not generating one
    stop_det  = (st != S_IDLE) & (st != S_STOP) & scl_i & sda_i & ~sda_q;
    al_now    = al_cond | stop_det;
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      st       <= S_IDLE;
      prer     <= 16'hFFFF;
      en       <= 1'b0;
      ien      <= 1'b0;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      sh       <= 8'h00;
      rxack    <= 1'b0;
      busy     <= 1'b0;
      al       <= 1'b0;
      tip      <= 1'b0;
      iflag    <= 1'b0;
      bitcnt   <= 3'd0;
      q        <= 2'd0;
      cnt      <= 16'd0;
      idle_scl <= 1'b1;
      idle_sda <= 1'b1;
      c_sta    <= 1'b0;
      c_sto    <= 1'b0;
      c_rd     <= 1'b0;
      c_wr     <= 1'b0;
      c_ack    <= 1'b0;
      sda_q    <= 1'b1;
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
    end else begin
      sda_q <= sda_i;
      ack_o <= 1'b0;

      // bus START / STOP tracking
      if (scl_i && sda_q && !sda_i)
        busy <= 1'b1;
      else if (scl_i && !sda_q && sda_i)
        busy <= 1'b0;

      // register bus access
      if (acc) begin
        ack_o <= 1'b1;
        if (we_i) begin
          case (adr_i)
            3'd0: prer[7:0]  <= dat_i;
            3'd1: prer[15:8] <= dat_i;
            3'd2: begin
              en  <= dat_i[7];
              ien <= dat_i[6];
            end
            3'd3: txr <= dat_i;
            default: ;
          endcase
        end else begin
          case (adr_i)
            3'd0: dat_o <= prer[7:0];
            3'd1: dat_o <= prer[15:8];
            3'd2: dat_o <= {en, ien, 6'b000000};
            3'd3: dat_o <= rxr;
            3'd4: dat_o <= {rxack, busy, al, 3'b000, tip, iflag};
            default: dat_o <= 8'h00;
          endcase
        end
      end

      // AL clear on command with STA; AL set on arbitration loss
      if (cr_wr && dat_i[7]) al <= 1'b0;
      if (al_now)            al <= 1'b1;

      // IF: set on completion or arbitration loss; cleared by IACK
      if (fin || al_now)
        iflag <= 1'b1;
      else if (iack_wr)
        iflag <= 1'b0;

      // TIP
      if (cmd_acc)
        tip <= dat_i[5] | dat_i[4];
      else if (fin || al_now)
        tip <= 1'b0;

      // Command sequencer
      if (cmd_acc) begin
        c_sta  <= dat_i[7];
        c_sto  <= dat_i[6];
        c_rd   <= dat_i[5];
        c_wr   <= dat_i[4];
        c_ack  <= dat_i[3];
        sh     <= txr;
        bitcnt <= 3'd0;
        q      <= 2'd0;
        cnt    <= 16'd0;
        st     <= dat_i[7] ? S_START : (dat_i[4] ? S_TX : (dat_i[5] ? S_RX : S_STOP));
      end else if (st != S_IDLE) begin
        if (al_now) begin
          st       <= S_IDLE;
          idle_scl <= 1'b1;
          idle_sda <= 1'b1;
        end else if (tick_ok) begin
          cnt <= 16'd0;
          q   <= q + 2'd1;

          if (st == S_ACKTX && q == 2'd3)
            rxr <= sh;

          if (fin) begin
            st       <= S_IDLE;
            idle_scl <= ~fin_stop;   // hold clock low after non-STOP command
            idle_sda <= sda_o;
          end else begin
            case (st)
              S_START: begin
                if (q == 2'd3) begin
                  bitcnt <= 3'd0;
                  st     <= c_wr ? S_TX : (c_rd ? S_RX : S_STOP);
                end
              end
              S_TX: begin
                if (q == 2'd3) begin
                  if (bitcnt == 3'd7) begin
                    st     <= S_ACKRX;
                    bitcnt <= 3'd0;
                  end else begin
                    bitcnt <= bitcnt + 3'd1;
                    sh     <= {sh[6:0], 1'b0};
                  end
                end
              end
              S_RX: begin
                if (q == 2'd2) begin
                  sh <= {sh[6:0], sda_i};
                end else if (q == 2'd3) begin
                  if (bitcnt == 3'd7) begin
                    st     <= S_ACKTX;
                    bitcnt <= 3'd0;
                  end else begin
                    bitcnt <= bitcnt + 3'd1;
                  end
                end
              end
              S_ACKRX: begin
                if (q == 2'd2)
                  rxack <= sda_i;
                else if (q == 2'd3)
                  st <= S_STOP;     // only reached when STO is set
              end
              S_ACKTX: begin
                if (q == 2'd3)
                  st <= S_STOP;     // only reached when STO is set
              end
              default: ;
            endcase
          end
        end else if (!pause) cnt <= cnt + 16'd1;
      end
    end
  end

endmodule
