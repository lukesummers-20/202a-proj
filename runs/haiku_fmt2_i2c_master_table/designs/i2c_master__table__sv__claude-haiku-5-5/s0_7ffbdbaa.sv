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
    S_IDLE   = 4'd0,
    S_R0     = 4'd1,   // repeated START: release SDA, clock low
    S_STA_A  = 4'd2,   // SDA high, SCL released
    S_STA_B  = 4'd3,   // SDA low while SCL high (START)
    S_STA_C  = 4'd4,   // SDA low, SCL low
    S_STO_A  = 4'd5,   // SDA low, SCL low
    S_STO_B  = 4'd6,   // SDA low, SCL high
    S_STO_C  = 4'd7,   // SDA high, SCL high (STOP)
    S_BIT_L1 = 4'd8,   // SCL low, data set
    S_BIT_H1 = 4'd9,   // SCL released, wait for stretch then count
    S_BIT_H2 = 4'd10,  // SCL high, sample
    S_BIT_L2 = 4'd11,  // SCL low, data held
    S_HOLD   = 4'd12   // SCL held low, waiting for next command
  } state_t;

  state_t      state;
  logic [15:0] prer;
  logic [7:0]  ctr;
  logic [7:0]  txr;
  logic [7:0]  rxr;
  logic        rxack;
  logic        busy;
  logic        al;
  logic        tip;
  logic        ifl;
  logic        cmd_sto;
  logic        cmd_rd;
  logic        cmd_wr;
  logic        cmd_ack;
  logic [3:0]  bitcnt;
  logic [15:0] pcnt;
  logic        scl_q;
  logic        sda_q;

  logic        acc;
  logic [7:0]  rd_val;
  logic        bit_val;
  logic        send_one;
  logic        scl_d;
  logic        sda_d;
  logic        hold_wait;
  logic        tick;
  logic        bus_start;
  logic        bus_stop;
  logic        in_cmd;
  logic        in_sto;
  logic        al_cond;
  logic        al_event;
  logic        iack_clr;

  always_comb begin
    acc = cyc_i & stb_i & ~ack_o;
  end

  always_comb begin
    case (adr_i)
      3'd0:    rd_val = prer[7:0];
      3'd1:    rd_val = prer[15:8];
      3'd2:    rd_val = ctr;
      3'd3:    rd_val = rxr;
      3'd4:    rd_val = {rxack, busy, al, 3'b000, tip, ifl};
      default: rd_val = 8'h00;
    endcase
  end

  // data bit / acknowledge value driven during bit states
  always_comb begin
    if (bitcnt[3])
      bit_val = cmd_rd ? cmd_ack : 1'b1;
    else
      bit_val = cmd_wr ? txr[~bitcnt[2:0]] : 1'b1;
  end

  // true when the core releases SDA to send a 1 (arbitration relevant)
  always_comb begin
    if (bitcnt[3])
      send_one = cmd_rd & cmd_ack;
    else
      send_one = cmd_wr & txr[~bitcnt[2:0]];
  end

  always_comb begin
    case (state)
      S_IDLE:   begin scl_d = 1'b1; sda_d = 1'b1; end
      S_R0:     begin scl_d = 1'b0; sda_d = 1'b1; end
      S_STA_A:  begin scl_d = 1'b1; sda_d = 1'b1; end
      S_STA_B:  begin scl_d = 1'b1; sda_d = 1'b0; end
      S_STA_C:  begin scl_d = 1'b0; sda_d = 1'b0; end
      S_STO_A:  begin scl_d = 1'b0; sda_d = 1'b0; end
      S_STO_B:  begin scl_d = 1'b1; sda_d = 1'b0; end
      S_STO_C:  begin scl_d = 1'b1; sda_d = 1'b1; end
      S_BIT_L1: begin scl_d = 1'b0; sda_d = bit_val; end
      S_BIT_H1: begin scl_d = 1'b1; sda_d = bit_val; end
      S_BIT_H2: begin scl_d = 1'b1; sda_d = bit_val; end
      S_BIT_L2: begin scl_d = 1'b0; sda_d = bit_val; end
      default:  begin scl_d = 1'b0; sda_d = 1'b0; end  // S_HOLD
    endcase
  end

  assign scl_o = scl_d;
  assign sda_o = sda_d;

  always_comb begin
    in_cmd    = (state != S_IDLE) && (state != S_HOLD);
    in_sto    = (state == S_STO_A) || (state == S_STO_B) || (state == S_STO_C);
    hold_wait = scl_d & ~scl_i;
    tick      = (pcnt == prer);
    bus_start = scl_i & scl_q & sda_q & ~sda_i;
    bus_stop  = scl_i & scl_q & ~sda_q & sda_i;
    al_cond   = (state == S_BIT_H2) & scl_i & send_one & ~sda_i;
    al_event  = al_cond | (in_cmd & ~in_sto & bus_stop);
    inta_o    = ifl & ctr[6];
    iack_clr  = acc & we_i & (adr_i == 3'd4) & dat_i[0];
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      state   <= S_IDLE;
      prer    <= 16'hFFFF;
      ctr     <= 8'h00;
      txr     <= 8'h00;
      rxr     <= 8'h00;
      rxack   <= 1'b0;
      busy    <= 1'b0;
      al      <= 1'b0;
      tip     <= 1'b0;
      ifl     <= 1'b0;
      cmd_sto <= 1'b0;
      cmd_rd  <= 1'b0;
      cmd_wr  <= 1'b0;
      cmd_ack <= 1'b0;
      bitcnt  <= 4'd0;
      pcnt    <= 16'd0;
      scl_q   <= 1'b1;
      sda_q   <= 1'b1;
      ack_o   <= 1'b0;
      dat_o   <= 8'h00;
    end else begin
      scl_q <= scl_i;
      sda_q <= sda_i;
      ack_o <= acc;

      if (acc) begin
        dat_o <= rd_val;
      end

      if (busy_update_dummy_guard_unused_placeholder_never_true) begin
        busy <= busy;
      end

      // BUSY follows the bus
      if (bus_start)
        busy <= 1'b1;
      else if (bus_stop)
        busy <= 1'b0;

      // IACK clear (before engine so command completion wins a race)
      if (iack_clr)
        ifl <= 1'b0;

      // Command engine
      if (in_cmd) begin
        if (al_event) begin
          state <= S_IDLE;
          tip   <= 1'b0;
          al    <= 1'b1;
          ifl   <= 1'b1;
          pcnt  <= 16'd0;
        end else if (hold_wait) begin
          pcnt <= pcnt;
        end else if (tick) begin
          pcnt <= 16'd0;
          case (state)
            S_R0:     state <= S_STA_A;
            S_STA_A:  state <= S_STA_B;
            S_STA_B:  state <= S_STA_C;
            S_STA_C: begin
              if (cmd_rd | cmd_wr) state <= S_BIT_L1;
              else                 state <= S_STO_A;
            end
            S_BIT_L1: state <= S_BIT_H1;
            S_BIT_H1: state <= S_BIT_H2;
            S_BIT_H2: begin
              state <= S_BIT_L2;
              if (cmd_rd && !bitcnt[3])
                rxr <= {rxr[6:0], sda_i};
              if (cmd_wr && bitcnt[3])
                rxack <= sda_i;
            end
            S_BIT_L2: begin
              if (bitcnt[3]) begin
                if (cmd_sto) begin
                  state <= S_STO_A;
                end else begin
                  state <= S_HOLD;
                  tip   <= 1'b0;
                  ifl   <= 1'b1;
                end
              end else begin
                bitcnt <= bitcnt + 4'd1;
                state  <= S_BIT_L1;
              end
            end
            S_STO_A: state <= S_STO_B;
            S_STO_B: state <= S_STO_C;
            S_STO_C: begin
              state <= S_IDLE;
              tip   <= 1'b0;
              ifl   <= 1'b1;
            end
            default: ;
          endcase
        end else begin
          pcnt <= pcnt + 16'd1;
        end
      end

      // Bus register writes
      if (acc && we_i) begin
        case (adr_i)
          3'd0: prer[7:0]  <= dat_i;
          3'd1: prer[15:8] <= dat_i;
          3'd2: ctr        <= dat_i;
          3'd3: txr        <= dat_i;
          3'd4: begin
            if (ctr[7] && (dat_i[6] | dat_i[5] | dat_i[4])) begin
              tip     <= 1'b1;
              cmd_sto <= dat_i[6];
              cmd_rd  <= dat_i[5];
              cmd_wr  <= dat_i[4];
              cmd_ack <= dat_i[3];
              bitcnt  <= 4'd0;
              pcnt    <= 16'd0;
              if (dat_i[7]) begin
                al    <= 1'b0;
                state <= (state == S_HOLD) ? S_R0 : S_STA_A;
              end else if (dat_i[5] | dat_i[4]) begin
                state <= S_BIT_L1;
              end else begin
                state <= S_STO_A;
              end
            end
          end
          default: ;
        endcase
      end
    end
  end

endmodule
