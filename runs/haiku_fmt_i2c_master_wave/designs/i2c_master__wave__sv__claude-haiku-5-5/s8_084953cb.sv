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

  typedef enum logic [2:0] {S_IDLE, S_HOLD, S_START, S_BYTE, S_STOP} st_t;

  st_t        st;
  logic [15:0] prer;
  logic [15:0] cnt;
  logic       en, ien, al, if_r, busy, rxack;
  logic [7:0] txr, rxr, shreg;
  logic [1:0] q;
  logic [3:0] b;
  logic       cmd_wr, cmd_rd, cmd_sto, ack_cmd;
  logic       scl_prev, sda_prev;

  logic       tip, chk, access, gate, bus_start, bus_stop;
  logic       lost_stop, arb_lost, lost_all;
  logic [7:0] sr, rd_mux;

  always_comb begin
    access    = cyc_i & stb_i & ~ack_o;
    gate      = scl_o & ~scl_i;
    bus_start = scl_i & scl_prev & ~sda_i & sda_prev;
    bus_stop  = scl_i & scl_prev & sda_i & ~sda_prev;
    tip       = (st == S_START) || (st == S_BYTE) || (st == S_STOP);
    sr        = {rxack, busy, al, 3'b000, tip, if_r};
    chk       = (b < 4'd8) ? cmd_wr : cmd_rd;
    lost_stop = ((st == S_START) || (st == S_BYTE)) && bus_stop;
    arb_lost  = (st == S_BYTE) && (q == 2'd2) && ~gate && (cnt == prer)
                && sda_o && chk && ~sda_i;
    lost_all  = lost_stop | arb_lost;
    case (adr_i)
      3'd0:    rd_mux = prer[7:0];
      3'd1:    rd_mux = prer[15:8];
      3'd2:    rd_mux = {en, ien, 6'b000000};
      3'd3:    rd_mux = rxr;
      3'd4:    rd_mux = sr;
      default: rd_mux = 8'h00;
    endcase
    inta_o = if_r & ien;
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      prer     <= 16'hFFFF;
      en       <= 1'b0;
      ien      <= 1'b0;
      al       <= 1'b0;
      if_r     <= 1'b0;
      busy     <= 1'b0;
      rxack    <= 1'b0;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      shreg    <= 8'h00;
      q        <= 2'd0;
      b        <= 4'd0;
      cnt      <= 16'd0;
      cmd_wr   <= 1'b0;
      cmd_rd   <= 1'b0;
      cmd_sto  <= 1'b0;
      ack_cmd  <= 1'b0;
      scl_prev <= 1'b1;
      sda_prev <= 1'b1;
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
      st       <= S_IDLE;
      scl_o    <= 1'b1;
      sda_o    <= 1'b1;
    end else begin
      ack_o    <= access;
      scl_prev <= scl_i;
      sda_prev <= sda_i;

      if (bus_start)
        busy <= 1'b1;
      else if (bus_stop)
        busy <= 1'b0;

      if (access) begin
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
              if (dat_i[0])
                if_r <= 1'b0;
              if (en && (st == S_IDLE || st == S_HOLD) &&
                  (dat_i[7] | dat_i[6] | dat_i[5] | dat_i[4])) begin
                cmd_wr  <= dat_i[4];
                cmd_rd  <= dat_i[5];
                cmd_sto <= dat_i[6];
                ack_cmd <= dat_i[3];
                if (dat_i[7]) begin
                  st    <= S_START;
                  q     <= 2'd0;
                  sda_o <= 1'b1;
                  al    <= 1'b0;
                end else if (dat_i[4] | dat_i[5]) begin
                  st    <= S_BYTE;
                  q     <= 2'd0;
                  b     <= 4'd0;
                  shreg <= txr;
                  scl_o <= 1'b0;
                  sda_o <= dat_i[4] ? txr[7] : 1'b1;
                end else begin
                  st    <= S_STOP;
                  q     <= 2'd0;
                  scl_o <= 1'b0;
                  sda_o <= 1'b0;
                end
              end
            end
            default: ;
          endcase
        end
      end

      // Command engine: clock generation and bit/condition sequencing
      if (st == S_IDLE || st == S_HOLD) begin
        cnt <= 16'd0;
      end else if (lost_all) begin
        st    <= S_IDLE;
        scl_o <= 1'b1;
        sda_o <= 1'b1;
        al    <= 1'b1;
        if_r  <= 1'b1;
        cnt   <= 16'd0;
        q     <= 2'd0;
      end else if (gate) begin
        // clock stretched by slave: hold the count
      end else if (cnt == prer) begin
        cnt <= 16'd0;
        case (st)
          S_START: begin
            case (q)
              2'd0: begin
                scl_o <= 1'b1;
                q     <= 2'd1;
              end
              2'd1: begin
                sda_o <= 1'b0;
                q     <= 2'd2;
              end
              2'd2: begin
                scl_o <= 1'b0;
                q     <= 2'd3;
              end
              default: begin
                if (cmd_wr | cmd_rd) begin
                  st    <= S_BYTE;
                  q     <= 2'd0;
                  b     <= 4'd0;
                  shreg <= txr;
                  sda_o <= cmd_wr ? txr[7] : 1'b1;
                end else if (cmd_sto) begin
                  st    <= S_STOP;
                  q     <= 2'd0;
                  scl_o <= 1'b0;
                  sda_o <= 1'b0;
                end else begin
                  st   <= S_HOLD;
                  q    <= 2'd0;
                  if_r <= 1'b1;
                end
              end
            endcase
          end

          S_BYTE: begin
            case (q)
              2'd0: begin
                scl_o <= 1'b1;
                q     <= 2'd1;
              end
              2'd1: begin
                q <= 2'd2;
              end
              2'd2: begin
                scl_o <= 1'b0;
                q     <= 2'd3;
                if (b < 4'd8 && cmd_rd)
                  shreg <= {shreg[6:0], sda_i};
                if (b == 4'd8 && cmd_wr)
                  rxack <= sda_i;
              end
              default: begin
                q <= 2'd0;
                if (b == 4'd8) begin
                  if (cmd_rd)
                    rxr <= shreg;
                  if (cmd_sto) begin
                    st    <= S_STOP;
                    scl_o <= 1'b0;
                    sda_o <= 1'b0;
                  end else begin
                    st   <= S_HOLD;
                    if_r <= 1'b1;
                  end
                end else begin
                  b <= b + 4'd1;
                  if (cmd_wr)
                    shreg <= {shreg[6:0], 1'b0};
                  if (b == 4'd7)
                    sda_o <= cmd_rd ? ack_cmd : 1'b1;
                  else if (cmd_wr)
                    sda_o <= shreg[6];
                end
              end
            endcase
          end

          S_STOP: begin
            case (q)
              2'd0: begin
                scl_o <= 1'b1;
                q     <= 2'd1;
              end
              2'd1: begin
                sda_o <= 1'b1;
                q     <= 2'd2;
              end
              default: begin
                st   <= S_IDLE;
                q    <= 2'd0;
                if_r <= 1'b1;
              end
            endcase
          end

          default: ;
        endcase
      end else begin
        cnt <= cnt + 16'd1;
      end
    end
  end

endmodule
