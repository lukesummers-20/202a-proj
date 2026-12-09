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
    S_RS0  = 4'd1,   // release data (repeated start prelude)
    S_RS1  = 4'd2,   // release clock, wait for high
    S_SS1  = 4'd3,   // START: data falls while clock high
    S_SS2  = 4'd4,   // START: clock falls
    S_DAT  = 4'd5,   // byte bit transfer (q = quarter)
    S_ACK  = 4'd6,   // ninth clock pulse
    S_STO0 = 4'd7,   // STOP: data low while clock low
    S_STO1 = 4'd8,   // STOP: clock released
    S_STO2 = 4'd9    // STOP: data released while clock high
  } state_t;

  state_t      st;
  logic [1:0]  q;
  logic [2:0]  bc;
  logic [15:0] cnt;
  logic [15:0] prer;
  logic [7:0]  ctr;
  logic [7:0]  txr;
  logic [7:0]  rxr;
  logic [7:0]  shreg;
  logic        cmd_rd, cmd_wr, cmd_sto, cmd_ack;
  logic        rxack, busy, al, tip, if_flag_q, held;
  logic        prev_scl, prev_sda;
  logic        scl_c, sda_c;

  wire acc       = cyc_i & stb_i & ~ack_o;
  wire adv       = (cnt == prer);
  wire q_is1     = (q == 2'd1);
  wire q_is2     = (q == 2'd2);
  wire q_is3     = (q == 2'd3);
  wire rel_wait  = (st == S_RS1) || (st == S_STO1) ||
                   ((st == S_DAT || st == S_ACK) && q_is1);
  wire bus_start = prev_scl & scl_i & prev_sda & ~sda_i;
  wire bus_stop  = prev_scl & scl_i & ~prev_sda & sda_i;
  wire own_stop  = (st == S_STO0) || (st == S_STO1) || (st == S_STO2);
  wire in_cmd    = (st != S_IDLE);

  wire al_dat  = adv & (st == S_DAT) & q_is2 & cmd_wr & shreg[7] & ~sda_i;
  wire al_ack  = adv & (st == S_ACK) & q_is2 & cmd_rd & cmd_ack & ~sda_i;
  wire al_rs   = adv & (st == S_RS1) & ~sda_i;
  wire al_stop = bus_stop & ~own_stop;
  wire al_now  = in_cmd & (al_dat | al_ack | al_rs | al_stop);

  // Output generation (registered state drives combinational line levels)
  always_comb begin
    case (st)
      S_RS0:   begin scl_c = ~held;                         sda_c = 1'b1;     end
      S_RS1:   begin scl_c = 1'b1;                          sda_c = 1'b1;     end
      S_SS1:   begin scl_c = 1'b1;                          sda_c = 1'b0;     end
      S_SS2:   begin scl_c = 1'b0;                          sda_c = 1'b0;     end
      S_DAT:   begin scl_c = (q == 2'd1) || (q == 2'd2);
                     sda_c = cmd_wr ? shreg[7] : 1'b1;                          end
      S_ACK:   begin scl_c = (q == 2'd1) || (q == 2'd2);
                     sda_c = cmd_rd ? cmd_ack : 1'b1;                           end
      S_STO0:  begin scl_c = 1'b0;                          sda_c = 1'b0;     end
      S_STO1:  begin scl_c = 1'b1;                          sda_c = 1'b0;     end
      S_STO2:  begin scl_c = 1'b1;                          sda_c = 1'b1;     end
      default: begin scl_c = ~held;                         sda_c = 1'b1;     end
    endcase
  end

  assign scl_o  = scl_c;
  assign sda_o  = sda_c;
  assign inta_o = if_flag_q & ctr[6];

  always_ff @(posedge clk) begin
    if (rst) begin
      prer     <= 16'hFFFF;
      ctr      <= 8'h00;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      shreg    <= 8'h00;
      cmd_rd   <= 1'b0;
      cmd_wr   <= 1'b0;
      cmd_sto  <= 1'b0;
      cmd_ack  <= 1'b0;
      rxack    <= 1'b0;
      busy     <= 1'b0;
      al       <= 1'b0;
      tip      <= 1'b0;
      if_flag_q      <= 1'b0;
      held     <= 1'b0;
      prev_scl <= 1'b1;
      prev_sda <= 1'b1;
      st       <= S_IDLE;
      q        <= 2'd0;
      bc       <= 3'd0;
      cnt      <= 16'd0;
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
    end else begin
      prev_scl <= scl_i;
      prev_sda <= sda_i;
      ack_o    <= acc;

      // Register bus access
      if (acc) begin
        if (we_i) begin
          case (adr_i)
            3'd0: prer[7:0]  <= dat_i;
            3'd1: prer[15:8] <= dat_i;
            3'd2: ctr        <= dat_i;
            3'd3: txr        <= dat_i;
            3'd4: begin
              if (dat_i[0]) if_flag_q <= 1'b0;
              if (ctr[7] && (dat_i[6] | dat_i[5] | dat_i[4])) begin
                cmd_sto <= dat_i[6];
                cmd_rd  <= dat_i[5];
                cmd_wr  <= dat_i[4];
                cmd_ack <= dat_i[3];
                tip     <= dat_i[5] | dat_i[4];
                if (dat_i[7]) al <= 1'b0;
                shreg   <= txr;
                cnt     <= 16'd0;
                q       <= 2'd0;
                bc      <= 3'd0;
                if (dat_i[7])                 st <= S_RS0;
                else if (dat_i[5] | dat_i[4]) st <= S_DAT;
                else                          st <= S_STO0;
              end
            end
            default: ;
          endcase
        end else begin
          case (adr_i)
            3'd0:    dat_o <= prer[7:0];
            3'd1:    dat_o <= prer[15:8];
            3'd2:    dat_o <= ctr;
            3'd3:    dat_o <= rxr;
            3'd4:    dat_o <= {rxack, busy, al, 3'b000, tip, if_flag_q};
            default: dat_o <= 8'h00;
          endcase
        end
      end

      // Bus START / STOP tracking for BUSY
      if (bus_start)
        busy <= 1'b1;
      else if (bus_stop)
        busy <= 1'b0;

      // Command engine
      if (st != S_IDLE) begin
        if (al_now) begin
          al   <= 1'b1;
          if_flag_q  <= 1'b1;
          tip  <= 1'b0;
          held <= 1'b0;
          st   <= S_IDLE;
          cnt  <= 16'd0;
        end else if (rel_wait && !scl_i) begin
          cnt <= 16'd0;
        end else if (adv) begin
          cnt <= 16'd0;
          q   <= q + 2'd1;
          case (st)
            S_RS0: st <= S_RS1;
            S_RS1: st <= S_SS1;
            S_SS1: begin
              st   <= S_SS2;
              held <= 1'b1;
            end
            S_SS2: begin
              q  <= 2'd0;
              bc <= 3'd0;
              if (cmd_rd | cmd_wr) begin
                st <= S_DAT;
              end else if (cmd_sto) begin
                st <= S_STO0;
              end else begin
                if_flag_q <= 1'b1;
                tip <= 1'b0;
                st  <= S_IDLE;
              end
            end
            S_DAT: begin
              if (q_is2 && cmd_rd)
                shreg <= {shreg[6:0], sda_i};
              if (q_is3) begin
                if (cmd_wr)
                  shreg <= {shreg[6:0], 1'b0};
                if (bc == 3'd7) begin
                  st <= S_ACK;
                  q  <= 2'd0;
                end else begin
                  bc <= bc + 3'd1;
                end
              end
            end
            S_ACK: begin
              if (q_is2 && cmd_wr)
                rxack <= sda_i;
              if (q_is3) begin
                if (cmd_rd)
                  rxr <= shreg;
                if (cmd_sto) begin
                  st <= S_STO0;
                end else begin
                  if_flag_q <= 1'b1;
                  tip <= 1'b0;
                  st  <= S_IDLE;
                end
              end
            end
            S_STO0: st <= S_STO1;
            S_STO1: st <= S_STO2;
            S_STO2: begin
              held <= 1'b0;
              if_flag_q  <= 1'b1;
              tip  <= 1'b0;
              st   <= S_IDLE;
            end
            default: st <= S_IDLE;
          endcase
        end else begin
          cnt <= cnt + 16'd1;
        end
      end else begin
        cnt <= 16'd0;
      end
    end
  end

endmodule
