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

  typedef enum logic [2:0] {S_IDLE, S_STA, S_BIT, S_ACK, S_STO} state_t;

  state_t      state;
  logic [1:0]  qtr;
  logic [2:0]  bitcnt;
  logic [15:0] cnt;
  logic [15:0] prer;
  logic        en, ien;
  logic [7:0]  txr, rxr;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic        rxack, busy, al, tip, iflag;
  logic        bus_held;
  logic        scl_prev, sda_prev;

  logic        scl_n, sda_n;
  logic        clk_ok, tick;
  logic        bus_start, bus_stop, arb_chk, lost;
  logic        acc;

  assign acc    = cyc_i && stb_i && !ack_o;
  assign inta_o = iflag && ien;
  assign scl_o  = scl_n;
  assign sda_o  = sda_n;
  assign clk_ok = !scl_n || scl_i;
  assign tick   = clk_ok && (cnt == prer);

  assign bus_start = scl_i && scl_prev && !sda_i && sda_prev;
  assign bus_stop  = scl_i && scl_prev && sda_i && !sda_prev;

  assign arb_chk = (state == S_BIT && c_wr && txr[3'd7 - bitcnt] && (qtr == 2'd1 || qtr == 2'd2)) ||
                   (state == S_ACK && c_rd && c_ack && (qtr == 2'd1 || qtr == 2'd2));

  assign lost = (state != S_IDLE) && (state != S_STO) &&
                (bus_stop || (arb_chk && scl_i && !sda_i));

  // Line levels as a function of the current sequencing state
  always_comb begin
    scl_n = 1'b1;
    sda_n = 1'b1;
    case (state)
      S_STA: begin
        case (qtr)
          2'd0:    begin scl_n = 1'b0; sda_n = 1'b1; end
          2'd1:    begin scl_n = 1'b1; sda_n = 1'b1; end
          2'd2:    begin scl_n = 1'b1; sda_n = 1'b0; end
          default: begin scl_n = 1'b0; sda_n = 1'b0; end
        endcase
      end
      S_BIT: begin
        scl_n = (qtr == 2'd1) || (qtr == 2'd2);
        sda_n = c_wr ? txr[3'd7 - bitcnt] : 1'b1;
      end
      S_ACK: begin
        scl_n = (qtr == 2'd1) || (qtr == 2'd2);
        sda_n = c_wr ? 1'b1 : c_ack;
      end
      S_STO: begin
        case (qtr)
          2'd0:    begin scl_n = 1'b0; sda_n = 1'b0; end
          2'd1:    begin scl_n = 1'b1; sda_n = 1'b0; end
          default: begin scl_n = 1'b1; sda_n = 1'b1; end
        endcase
      end
      default: begin
        scl_n = !bus_held;
        sda_n = 1'b1;
      end
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      state    <= S_IDLE;
      qtr      <= 2'd0;
      bitcnt   <= 3'd0;
      cnt      <= 16'd0;
      prer     <= 16'hFFFF;
      en       <= 1'b0;
      ien      <= 1'b0;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      c_sta    <= 1'b0;
      c_sto    <= 1'b0;
      c_rd     <= 1'b0;
      c_wr     <= 1'b0;
      c_ack    <= 1'b0;
      rxack    <= 1'b0;
      busy     <= 1'b0;
      al       <= 1'b0;
      tip      <= 1'b0;
      iflag    <= 1'b0;
      bus_held <= 1'b0;
      scl_prev <= 1'b1;
      sda_prev <= 1'b1;
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
    end else begin
      scl_prev <= scl_i;
      sda_prev <= sda_i;
      ack_o    <= 1'b0;

      // BUSY follows the bus
      if (bus_start)
        busy <= 1'b1;
      else if (bus_stop)
        busy <= 1'b0;

      // prescale/bit timing counter
      if (state == S_IDLE || tick)
        cnt <= 16'd0;
      else if (clk_ok)
        cnt <= cnt + 16'd1;

      // host register access
      if (acc) begin
        ack_o <= 1'b1;
        if (!we_i) begin
          case (adr_i)
            3'd0:    dat_o <= prer[7:0];
            3'd1:    dat_o <= prer[15:8];
            3'd2:    dat_o <= {en, ien, 6'b000000};
            3'd3:    dat_o <= rxr;
            3'd4:    dat_o <= {rxack, busy, al, 3'b000, tip, iflag};
            default: dat_o <= 8'h00;
          endcase
        end else begin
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
              if (en && (dat_i[5] || dat_i[4] || dat_i[6])) begin
                c_sta <= dat_i[7];
                c_sto <= dat_i[6];
                c_rd  <= dat_i[5];
                c_wr  <= dat_i[4];
                c_ack <= dat_i[3];
                if (dat_i[7])
                  al <= 1'b0;
                if (dat_i[5] || dat_i[4])
                  tip <= 1'b1;
                if (dat_i[7]) begin
                  state <= S_STA;
                  qtr   <= bus_held ? 2'd0 : 2'd1;
                end else if (dat_i[5] || dat_i[4]) begin
                  state  <= S_BIT;
                  bitcnt <= 3'd0;
                  qtr    <= 2'd0;
                end else begin
                  state <= S_STO;
                  qtr   <= 2'd0;
                end
              end
            end
            default: ;
          endcase
        end
      end

      // command sequencing
      if (lost) begin
        state    <= S_IDLE;
        al       <= 1'b1;
        iflag    <= 1'b1;
        tip      <= 1'b0;
        bus_held <= 1'b0;
      end else if (tick) begin
        case (state)
          S_STA: begin
            if (qtr == 2'd3) begin
              bus_held <= 1'b1;
              if (c_rd || c_wr) begin
                state  <= S_BIT;
                bitcnt <= 3'd0;
                qtr    <= 2'd0;
              end else if (c_sto) begin
                state <= S_STO;
                qtr   <= 2'd0;
              end else begin
                state <= S_IDLE;
                iflag <= 1'b1;
                tip   <= 1'b0;
              end
            end else begin
              qtr <= qtr + 2'd1;
            end
          end

          S_BIT: begin
            if (qtr == 2'd2 && c_rd)
              rxr <= {rxr[6:0], sda_i};
            if (qtr == 2'd3) begin
              qtr <= 2'd0;
              if (bitcnt == 3'd7)
                state <= S_ACK;
              else
                bitcnt <= bitcnt + 3'd1;
            end else begin
              qtr <= qtr + 2'd1;
            end
          end

          S_ACK: begin
            if (qtr == 2'd2 && c_wr)
              rxack <= sda_i;
            if (qtr == 2'd3) begin
              if (c_sto) begin
                state <= S_STO;
                qtr   <= 2'd0;
              end else begin
                state <= S_IDLE;
                iflag <= 1'b1;
                tip   <= 1'b0;
              end
            end else begin
              qtr <= qtr + 2'd1;
            end
          end

          S_STO: begin
            if (qtr == 2'd2) begin
              state    <= S_IDLE;
              iflag    <= 1'b1;
              tip      <= 1'b0;
              bus_held <= 1'b0;
            end else begin
              qtr <= qtr + 2'd1;
            end
          end

          default: ;
        endcase
      end
    end
  end

endmodule
