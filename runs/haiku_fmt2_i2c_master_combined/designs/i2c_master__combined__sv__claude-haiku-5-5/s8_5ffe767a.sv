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

  typedef enum logic [2:0] {S_IDLE, S_START, S_BYTE, S_STOP, S_HOLD} state_t;

  state_t      st;
  logic [1:0]  u;
  logic [3:0]  bi;
  logic [15:0] cnt;
  logic [15:0] prer;
  logic        en, ien;
  logic [7:0]  txr, rxr;
  logic        rxack, busy, al, tip, iflag;
  logic        held;
  logic        cmd_sto, cmd_rd, cmd_wr, cmd_ack;
  logic        scl_d, sda_d;

  logic        tick, unit_end;
  logic        bus_start, bus_stop;
  logic [3:0]  bn;
  logic        nbit;
  logic        acc;
  logic [7:0]  rd_mux;
  logic        sample, arb_w, arb_r, arb_bus, lost;

  always_comb begin
    tick      = !scl_o || scl_i;
    unit_end  = (cnt == prer);
    bus_start = scl_i && scl_d && !sda_i && sda_d;
    bus_stop  = scl_i && scl_d && sda_i && !sda_d;
    bn        = bi + 4'd1;
    nbit      = (bn == 4'd8) ? (cmd_rd ? cmd_ack : 1'b1)
                             : (cmd_wr ? txr[~bn[2:0]] : 1'b1);
    acc       = cyc_i && stb_i && !ack_o;
    sample    = (st == S_BYTE) && (u == 2'd3) && tick && unit_end;
    arb_w     = sample && (bi != 4'd8) && cmd_wr && sda_o && !sda_i;
    arb_r     = sample && (bi == 4'd8) && !cmd_wr && sda_o && !sda_i;
    arb_bus   = bus_stop && ((st == S_START) || (st == S_BYTE));
    lost      = arb_w || arb_r || arb_bus;
  end

  always_comb begin
    case (adr_i)
      3'd0:    rd_mux = prer[7:0];
      3'd1:    rd_mux = prer[15:8];
      3'd2:    rd_mux = {en, ien, 6'd0};
      3'd3:    rd_mux = rxr;
      3'd4:    rd_mux = {rxack, busy, al, 3'd0, tip, iflag};
      default: rd_mux = 8'd0;
    endcase
  end

  always_comb begin
    inta_o = iflag && ien;
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      st      <= S_IDLE;
      u       <= 2'd0;
      bi      <= 4'd0;
      cnt     <= 16'd0;
      prer    <= 16'hFFFF;
      en      <= 1'b0;
      ien     <= 1'b0;
      txr     <= 8'd0;
      rxr     <= 8'd0;
      rxack   <= 1'b0;
      busy    <= 1'b0;
      al      <= 1'b0;
      tip     <= 1'b0;
      iflag   <= 1'b0;
      held    <= 1'b0;
      cmd_sto <= 1'b0;
      cmd_rd  <= 1'b0;
      cmd_wr  <= 1'b0;
      cmd_ack <= 1'b0;
      scl_d   <= 1'b1;
      sda_d   <= 1'b1;
      scl_o   <= 1'b1;
      sda_o   <= 1'b1;
      ack_o   <= 1'b0;
      dat_o   <= 8'd0;
    end else begin
      scl_d <= scl_i;
      sda_d <= sda_i;
      ack_o <= acc;

      if (bus_start)     busy <= 1'b1;
      else if (bus_stop) busy <= 1'b0;

      // ---------------- register access ----------------
      if (acc) begin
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
              if (en && (dat_i[6] || dat_i[5] || dat_i[4])) begin
                cmd_sto <= dat_i[6];
                cmd_rd  <= dat_i[5];
                cmd_wr  <= dat_i[4];
                cmd_ack <= dat_i[3];
                cnt     <= 16'd0;
                bi      <= 4'd0;
                if (dat_i[7]) al <= 1'b0;
                if (dat_i[5] || dat_i[4]) tip <= 1'b1;
                if (dat_i[7]) begin
                  st <= S_START;
                  if (held) begin
                    u     <= 2'd0;
                    scl_o <= 1'b0;
                    sda_o <= 1'b1;
                  end else begin
                    u     <= 2'd1;
                    scl_o <= 1'b1;
                    sda_o <= 1'b1;
                  end
                end else if (dat_i[5] || dat_i[4]) begin
                  st    <= S_BYTE;
                  u     <= 2'd0;
                  scl_o <= 1'b0;
                  sda_o <= dat_i[4] ? txr[7] : 1'b1;
                end else begin
                  st    <= S_STOP;
                  u     <= 2'd0;
                  scl_o <= 1'b0;
                  sda_o <= 1'b0;
                end
              end
            end
            default: ;
          endcase
        end
      end

      // ---------------- command engine ----------------
      if ((st == S_START || st == S_BYTE || st == S_STOP) && tick) begin
        if (unit_end) begin
          cnt <= 16'd0;
          case (st)
            S_START: begin
              case (u)
                2'd0: begin
                  u     <= 2'd1;
                  scl_o <= 1'b1;
                end
                2'd1: begin
                  u     <= 2'd2;
                  sda_o <= 1'b0;
                end
                default: begin
                  held <= 1'b1;
                  if (cmd_rd || cmd_wr) begin
                    st    <= S_BYTE;
                    u     <= 2'd0;
                    bi    <= 4'd0;
                    scl_o <= 1'b0;
                    sda_o <= cmd_wr ? txr[7] : 1'b1;
                  end else if (cmd_sto) begin
                    st    <= S_STOP;
                    u     <= 2'd0;
                    scl_o <= 1'b0;
                    sda_o <= 1'b0;
                  end else begin
                    st    <= S_HOLD;
                    scl_o <= 1'b0;
                    tip   <= 1'b0;
                    iflag <= 1'b1;
                  end
                end
              endcase
            end

            S_BYTE: begin
              case (u)
                2'd0: u <= 2'd1;
                2'd1: begin
                  u     <= 2'd2;
                  scl_o <= 1'b1;
                end
                2'd2: u <= 2'd3;
                default: begin
                  if (bi != 4'd8) begin
                    bi    <= bn;
                    u     <= 2'd0;
                    scl_o <= 1'b0;
                    sda_o <= nbit;
                    if (cmd_rd) rxr <= {rxr[6:0], sda_i};
                  end else begin
                    if (cmd_wr) rxack <= sda_i;
                    if (cmd_sto) begin
                      st    <= S_STOP;
                      u     <= 2'd0;
                      scl_o <= 1'b0;
                      sda_o <= 1'b0;
                    end else begin
                      st    <= S_HOLD;
                      scl_o <= 1'b0;
                      held  <= 1'b1;
                      tip   <= 1'b0;
                      iflag <= 1'b1;
                    end
                  end
                end
              endcase
            end

            S_STOP: begin
              case (u)
                2'd0: begin
                  u     <= 2'd1;
                  scl_o <= 1'b1;
                end
                2'd1: begin
                  u     <= 2'd2;
                  sda_o <= 1'b1;
                end
                default: begin
                  st    <= S_IDLE;
                  held  <= 1'b0;
                  tip   <= 1'b0;
                  iflag <= 1'b1;
                end
              endcase
            end

            default: ;
          endcase
        end else begin
          cnt <= cnt + 16'd1;
        end
      end

      // ---------------- arbitration lost ----------------
      if (lost) begin
        st    <= S_IDLE;
        u     <= 2'd0;
        cnt   <= 16'd0;
        scl_o <= 1'b1;
        sda_o <= 1'b1;
        held  <= 1'b0;
        al    <= 1'b1;
        iflag <= 1'b1;
        tip   <= 1'b0;
      end
    end
  end

endmodule
