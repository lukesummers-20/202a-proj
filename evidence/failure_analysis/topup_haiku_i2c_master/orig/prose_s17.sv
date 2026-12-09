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
    S_IDLE = 4'd0,
    S_HOLD = 4'd1,
    S_RSTA = 4'd2,
    S_STA  = 4'd3,
    S_STO  = 4'd4,
    S_WBIT = 4'd5,
    S_RBIT = 4'd6,
    S_WACK = 4'd7,
    S_RACK = 4'd8
  } state_t;

  state_t      state;
  logic [15:0] prer;
  logic        en, ien;
  logic [7:0]  txr, rxr, sh;
  logic        iflag, al, tip, rxack, busy;
  logic [15:0] cnt;
  logic [1:0]  q;
  logic [2:0]  bcnt;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic        scl_q, sda_q;

  logic        active, adv, tick, at_end, stop_det, start_det;
  logic        acc, cmd_wr, lost_now;
  logic [7:0]  rd_mux;

  assign acc       = cyc_i & stb_i & ~ack_o;
  assign active    = (state != S_IDLE) && (state != S_HOLD);
  assign adv       = (~scl_o) | scl_i;
  assign tick      = adv & (cnt == prer);
  assign at_end    = tick & (q == 2'd3);
  assign start_det = scl_i & scl_q & ~sda_i & sda_q;
  assign stop_det  = scl_i & scl_q & sda_i & ~sda_q;
  assign cmd_wr    = acc & we_i & (adr_i == 3'd4) & en &
                     (dat_i[6] | dat_i[5] | dat_i[4]) &
                     ((state == S_IDLE) || (state == S_HOLD));

  assign lost_now  = active &
                     ((stop_det & (state != S_STO)) |
                      (at_end & (((state == S_WBIT) & sh[7] & ~sda_i) |
                                 ((state == S_RACK) & c_ack & ~sda_i))));

  assign inta_o    = iflag & ien;

  always_comb begin
    case (adr_i)
      3'd0:    rd_mux = prer[7:0];
      3'd1:    rd_mux = prer[15:8];
      3'd2:    rd_mux = {en, ien, 6'b000000};
      3'd3:    rd_mux = rxr;
      3'd4:    rd_mux = {rxack, busy, al, 3'b000, tip, iflag};
      default: rd_mux = 8'h00;
    endcase
  end

  always_comb begin
    scl_o = 1'b1;
    sda_o = 1'b1;
    case (state)
      S_HOLD: begin
        scl_o = 1'b0;
        sda_o = 1'b1;
      end
      S_RSTA: begin
        scl_o = q[1];
        sda_o = 1'b1;
      end
      S_STA: begin
        case (q)
          2'd0:    begin scl_o = 1'b1; sda_o = 1'b1; end
          2'd1,
          2'd2:    begin scl_o = 1'b1; sda_o = 1'b0; end
          default: begin scl_o = 1'b0; sda_o = 1'b0; end
        endcase
      end
      S_STO: begin
        case (q)
          2'd0:    begin scl_o = 1'b0; sda_o = 1'b0; end
          2'd1,
          2'd2:    begin scl_o = 1'b1; sda_o = 1'b0; end
          default: begin scl_o = 1'b1; sda_o = 1'b1; end
        endcase
      end
      S_WBIT: begin
        scl_o = q[1];
        sda_o = sh[7];
      end
      S_RBIT: begin
        scl_o = q[1];
        sda_o = 1'b1;
      end
      S_WACK: begin
        scl_o = q[1];
        sda_o = 1'b1;
      end
      S_RACK: begin
        scl_o = q[1];
        sda_o = ~c_ack;
      end
      default: begin
        scl_o = 1'b1;
        sda_o = 1'b1;
      end
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      prer    <= 16'hFFFF;
      en     <= 1'b0;
      ien    <= 1'b0;
      txr    <= 8'h00;
      rxr    <= 8'h00;
      sh     <= 8'h00;
      iflag  <= 1'b0;
      al     <= 1'b0;
      tip    <= 1'b0;
      rxack  <= 1'b0;
      busy   <= 1'b0;
      cnt    <= 16'd0;
      q      <= 2'd0;
      bcnt   <= 3'd0;
      state  <= S_IDLE;
      c_sta  <= 1'b0;
      c_sto  <= 1'b0;
      c_rd   <= 1'b0;
      c_wr   <= 1'b0;
      c_ack  <= 1'b0;
      scl_q  <= 1'b1;
      sda_q  <= 1'b1;
      ack_o  <= 1'b0;
      dat_o  <= 8'h00;
    end else begin
      scl_q <= scl_i;
      sda_q <= sda_i;
      ack_o <= 1'b0;

      // bus activity monitor for BUSY
      if (start_det)
        busy <= 1'b1;
      else if (stop_det)
        busy <= 1'b0;

      // register access
      if (acc) begin
        ack_o <= 1'b1;
        dat_o <= rd_mux;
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
              if (dat_i[0]) iflag <= 1'b0;
            end
            default: ;
          endcase
        end
      end

      // bit counter for stretch-aware phase timing
      if (adv) begin
        if (tick) cnt <= 16'd0;
        else      cnt <= cnt + 16'd1;
      end

      // command acceptance
      if (cmd_wr) begin
        c_sta <= dat_i[7];
        c_sto <= dat_i[6];
        c_rd  <= dat_i[5];
        c_wr  <= dat_i[4];
        c_ack <= dat_i[3];
        if (dat_i[7]) al <= 1'b0;
        if (dat_i[5] | dat_i[4]) tip <= 1'b1;
        sh    <= txr;
        cnt   <= 16'd0;
        q     <= 2'd0;
        bcnt  <= 3'd0;
        if (dat_i[7])
          state <= (state == S_HOLD) ? S_RSTA : S_STA;
        else if (dat_i[4])
          state <= S_WBIT;
        else if (dat_i[5])
          state <= S_RBIT;
        else
          state <= S_STO;
      end
      else if (lost_now) begin
        state <= S_IDLE;
        al    <= 1'b1;
        tip   <= 1'b0;
        iflag <= 1'b1;
      end
      else if (active && tick) begin
        if (q != 2'd3) begin
          q <= q + 2'd1;
        end else begin
          q <= 2'd0;
          case (state)
            S_RSTA: state <= S_STA;
            S_STA: begin
              if (c_wr) begin
                state <= S_WBIT;
                bcnt  <= 3'd0;
              end else if (c_rd) begin
                state <= S_RBIT;
                bcnt  <= 3'd0;
              end else begin
                state <= S_STO;
              end
            end
            S_WBIT: begin
              sh <= {sh[6:0], 1'b0};
              if (bcnt == 3'd7)
                state <= S_WACK;
              else
                bcnt <= bcnt + 3'd1;
            end
            S_WACK: begin
              rxack <= sda_i;
              if (c_sto) begin
                state <= S_STO;
              end else begin
                state <= S_HOLD;
                iflag <= 1'b1;
                tip   <= 1'b0;
              end
            end
            S_RBIT: begin
              sh <= {sh[6:0], sda_i};
              if (bcnt == 3'd7)
                state <= S_RACK;
              else
                bcnt <= bcnt + 3'd1;
            end
            S_RACK: begin
              rxr <= sh;
              if (c_sto) begin
                state <= S_STO;
              end else begin
                state <= S_HOLD;
                iflag <= 1'b1;
                tip   <= 1'b0;
              end
            end
            S_STO: begin
              state <= S_IDLE;
              iflag <= 1'b1;
              tip   <= 1'b0;
            end
            default: ;
          endcase
        end
      end
    end
  end

endmodule
