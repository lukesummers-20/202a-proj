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

  typedef enum logic [2:0] {S_IDLE, S_HOLD, S_START, S_BYTE, S_STOP} state_t;

  state_t      st;
  logic [15:0] prer;
  logic [7:0]  ctr, txr, rxr, txsh, rxsh;
  logic        if_q, tip, al, busy, rxack;
  logic [15:0] cnt;
  logic [2:0]  ph;
  logic [3:0]  bitn;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic        prev_sda;
  logic        acc, en, ien, running, en_cnt, tick;
  logic        bus_start, bus_stop, al_data, lost;

  assign en      = ctr[7];
  assign ien     = ctr[6];
  assign acc     = cyc_i & stb_i & ~ack_o;
  assign running = (st == S_START) || (st == S_BYTE) || (st == S_STOP);
  assign en_cnt  = (~scl_o) | scl_i;
  assign tick    = running & (cnt == 16'd0) & en_cnt;
  assign bus_start = scl_i & prev_sda & ~sda_i;
  assign bus_stop  = scl_i & ~prev_sda & sda_i;
  assign al_data = tick & (st == S_BYTE) & (ph == 3'd2) &
                   ( ((bitn < 4'd8) & c_wr & txsh[7] & ~sda_i) |
                     ((bitn == 4'd8) & c_rd & c_ack & ~sda_i) );
  assign lost    = al_data | ((st == S_START || st == S_BYTE) & bus_stop);

  always_comb begin
    inta_o = if_q & ien;
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      prer     <= 16'hFFFF;
      ctr      <= 8'h00;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      txsh     <= 8'h00;
      rxsh     <= 8'h00;
      if_q     <= 1'b0;
      tip      <= 1'b0;
      al       <= 1'b0;
      busy     <= 1'b0;
      rxack    <= 1'b0;
      cnt      <= 16'd0;
      ph       <= 3'd0;
      bitn     <= 4'd0;
      c_sta    <= 1'b0;
      c_sto    <= 1'b0;
      c_rd     <= 1'b0;
      c_wr     <= 1'b0;
      c_ack    <= 1'b0;
      prev_sda <= 1'b1;
      st       <= S_IDLE;
      scl_o    <= 1'b1;
      sda_o    <= 1'b1;
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
    end else begin
      prev_sda <= sda_i;
      ack_o    <= acc;

      // prescale counter: reloads at every phase boundary, counts only
      // while the clock line is actually low or has been released and high
      if (!running || tick) cnt <= prer;
      else if (en_cnt)      cnt <= cnt - 16'd1;

      // register bus access
      if (acc) begin
        case (adr_i)
          3'd0: begin
            dat_o <= prer[7:0];
            if (we_i) prer[7:0] <= dat_i;
          end
          3'd1: begin
            dat_o <= prer[15:8];
            if (we_i) prer[15:8] <= dat_i;
          end
          3'd2: begin
            dat_o <= ctr;
            if (we_i) ctr <= {dat_i[7:6], 6'b000000};
          end
          3'd3: begin
            dat_o <= rxr;
            if (we_i) txr <= dat_i;
          end
          3'd4: begin
            dat_o <= {rxack, busy, al, 3'b000, tip, if_q};
            if (we_i) begin
              if (dat_i[0]) if_q <= 1'b0;
              if (en && (st == S_IDLE || st == S_HOLD) &&
                  (dat_i[6] | dat_i[5] | dat_i[4])) begin
                c_sta <= dat_i[7];
                c_sto <= dat_i[6];
                c_rd  <= dat_i[5];
                c_wr  <= dat_i[4];
                c_ack <= dat_i[3];
                txsh  <= txr;
                bitn  <= 4'd0;
                tip   <= 1'b1;
                if (dat_i[7]) al <= 1'b0;
                if (dat_i[7]) begin
                  st <= S_START;
                  if (st == S_IDLE) begin
                    ph <= 3'd2;               // bus already released
                  end else begin
                    ph    <= 3'd1;            // from HOLD: release data line
                    sda_o <= 1'b1;
                  end
                end else if (dat_i[5] | dat_i[4]) begin
                  st    <= S_BYTE;
                  ph    <= 3'd0;
                  scl_o <= 1'b0;
                end else begin
                  st    <= S_STOP;
                  ph    <= 3'd0;
                  scl_o <= 1'b0;
                end
              end
            end
          end
          default: dat_o <= 8'h00;
        endcase
      end

      // bit-level sequencer, advanced on each phase tick
      if (tick) begin
        case (st)
          S_START: begin
            case (ph)
              3'd1: begin ph <= 3'd2; scl_o <= 1'b1; end
              3'd2: begin ph <= 3'd3; sda_o <= 1'b0; end
              3'd3: begin ph <= 3'd4; scl_o <= 1'b0; end
              default: begin
                if (c_wr | c_rd) begin
                  st   <= S_BYTE;
                  ph   <= 3'd0;
                  bitn <= 4'd0;
                end else if (c_sto) begin
                  st <= S_STOP;
                  ph <= 3'd0;
                end else begin
                  st   <= S_HOLD;
                  tip  <= 1'b0;
                  if_q <= 1'b1;
                end
              end
            endcase
          end

          S_BYTE: begin
            case (ph)
              3'd0: begin
                ph <= 3'd1;
                if (bitn == 4'd8) sda_o <= c_wr ? 1'b1 : c_ack;
                else              sda_o <= c_wr ? txsh[7] : 1'b1;
              end
              3'd1: begin
                ph    <= 3'd2;
                scl_o <= 1'b1;
              end
              3'd2: begin
                ph <= 3'd3;
                if (bitn == 4'd8) begin
                  if (c_wr) rxack <= sda_i;
                end else if (c_rd) begin
                  rxsh <= {rxsh[6:0], sda_i};
                end
              end
              default: begin
                ph    <= 3'd0;
                scl_o <= 1'b0;
                bitn  <= bitn + 4'd1;
                if (c_wr && (bitn < 4'd8)) txsh <= {txsh[6:0], 1'b0};
                if (bitn == 4'd8) begin
                  if (c_rd) rxr <= rxsh;
                  if (c_sto) begin
                    st <= S_STOP;
                    ph <= 3'd0;
                  end else begin
                    st  <= S_HOLD;
                    tip <= 1'b0;
                    if_q <= 1'b1;
                  end
                end
              end
            endcase
          end

          S_STOP: begin
            case (ph)
              3'd0: begin ph <= 3'd1; sda_o <= 1'b0; end
              3'd1: begin ph <= 3'd2; scl_o <= 1'b1; end
              3'd2: begin ph <= 3'd3; sda_o <= 1'b1; end
              default: begin
                st   <= S_IDLE;
                tip  <= 1'b0;
                if_q <= 1'b1;
              end
            endcase
          end

          default: ;
        endcase
      end

      // bus busy tracking (START / STOP on the bus, from any device)
      if (bus_start)     busy <= 1'b1;
      else if (bus_stop) busy <= 1'b0;

      // arbitration lost: release both lines and abandon the command
      if (lost) begin
        st    <= S_IDLE;
        scl_o <= 1'b1;
        sda_o <= 1'b1;
        tip   <= 1'b0;
        al    <= 1'b1;
        if_q  <= 1'b1;
      end
    end
  end

endmodule
