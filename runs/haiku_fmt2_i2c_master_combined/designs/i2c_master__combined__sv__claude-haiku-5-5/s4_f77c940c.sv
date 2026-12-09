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

  typedef enum logic [1:0] {S_IDLE, S_START, S_BYTE, S_STOP} state_t;
  state_t state;

  logic [1:0]  q;        // quarter-phase within a bit (each P cycles)
  logic [3:0]  bitn;     // 0..7 data bits, 8 = ninth (ack) pulse
  logic [15:0] cnt;      // cycle counter within a quarter
  logic [15:0] prer;
  logic [7:0]  shreg;    // transmit shift register
  logic [7:0]  rxr;      // receive register
  logic [7:0]  txr;      // transmit register
  logic [7:0]  ctr;      // EN = ctr[7], IEN = ctr[6]
  logic        hold;     // core holds the bus
  logic        c_sto, c_rd, c_wr, c_ack;
  logic        tip, al, iflag, rxack, busy;
  logic        prev_scl, prev_sda;

  logic acc, cr_wr, cmd_go, clk_ok, qdone, stop_seen, data_arb, arb_lost;

  always_comb begin
    acc       = cyc_i & stb_i & ~ack_o;
    cr_wr     = acc & we_i & (adr_i == 3'd4);
    cmd_go    = cr_wr & ctr[7] & (dat_i[6] | dat_i[5] | dat_i[4]);
    clk_ok    = ~scl_o | scl_i;
    qdone     = clk_ok & (cnt == prer);
    stop_seen = scl_i & prev_scl & ~prev_sda & sda_i;
    data_arb  = (bitn < 4'd8) ? (c_wr & shreg[7]) : (c_rd & c_ack);
    arb_lost  = ((state == S_START || state == S_BYTE) && stop_seen) ||
                (state == S_BYTE && q == 2'd2 && qdone && data_arb && !sda_i);
  end

  assign inta_o = iflag & ctr[6];

  always_ff @(posedge clk) begin
    if (rst) begin
      state    <= S_IDLE;
      q        <= 2'd0;
      bitn     <= 4'd0;
      cnt      <= 16'd0;
      prer     <= 16'hFFFF;
      shreg    <= 8'h00;
      rxr      <= 8'h00;
      txr      <= 8'h00;
      ctr      <= 8'h00;
      hold     <= 1'b0;
      c_sto    <= 1'b0;
      c_rd     <= 1'b0;
      c_wr     <= 1'b0;
      c_ack    <= 1'b0;
      tip      <= 1'b0;
      al       <= 1'b0;
      iflag    <= 1'b0;
      rxack    <= 1'b0;
      busy     <= 1'b0;
      prev_scl <= 1'b1;
      prev_sda <= 1'b1;
      scl_o    <= 1'b1;
      sda_o    <= 1'b1;
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
    end else begin
      ack_o    <= acc;
      prev_scl <= scl_i;
      prev_sda <= sda_i;

      // bus-level BUSY tracking (START / STOP from any device)
      if (scl_i & prev_scl & prev_sda & ~sda_i) busy <= 1'b1;
      else if (stop_seen) busy <= 1'b0;

      // register writes
      if (acc && we_i && adr_i == 3'd0) prer[7:0]  <= dat_i;
      if (acc && we_i && adr_i == 3'd1) prer[15:8] <= dat_i;
      if (acc && we_i && adr_i == 3'd2) ctr <= {dat_i[7:6], 6'b000000};
      if (acc && we_i && adr_i == 3'd3) txr <= dat_i;

      // register reads
      if (acc && !we_i) begin
        case (adr_i)
          3'd0:    dat_o <= prer[7:0];
          3'd1:    dat_o <= prer[15:8];
          3'd2:    dat_o <= ctr;
          3'd3:    dat_o <= rxr;
          3'd4:    dat_o <= {rxack, busy, al, 3'b000, tip, iflag};
          default: dat_o <= 8'h00;
        endcase
      end

      // IACK (may be combined with a new command; set below takes priority)
      if (cr_wr && dat_i[0]) iflag <= 1'b0;

      // bit/quarter counter
      if (state == S_IDLE) cnt <= 16'd0;
      else if (qdone)      cnt <= 16'd0;
      else if (clk_ok)     cnt <= cnt + 16'd1;

      if (state != S_IDLE && arb_lost) begin
        // arbitration lost: release both lines, abandon command
        state <= S_IDLE;
        q     <= 2'd0;
        scl_o <= 1'b1;
        sda_o <= 1'b1;
        tip   <= 1'b0;
        al    <= 1'b1;
        iflag <= 1'b1;
        hold  <= 1'b0;
      end else begin
        case (state)
          S_IDLE: begin
            if (cmd_go) begin
              c_sto <= dat_i[6];
              c_rd  <= dat_i[5];
              c_wr  <= dat_i[4];
              c_ack <= dat_i[3];
              if (dat_i[7]) al <= 1'b0;
              if (dat_i[5] | dat_i[4]) tip <= 1'b1;
              shreg <= txr;
              bitn  <= 4'd0;
              if (dat_i[7]) begin
                state <= S_START;
                q     <= hold ? 2'd0 : 2'd1;   // repeated START starts with release of SDA
              end else if (dat_i[5] | dat_i[4]) begin
                state <= S_BYTE;
                q     <= 2'd0;
              end else begin
                state <= S_STOP;
                q     <= 2'd0;
              end
            end
          end

          S_START: begin
            case (q)
              2'd0: begin scl_o <= 1'b0; sda_o <= 1'b1; end
              2'd1: begin scl_o <= 1'b1; sda_o <= 1'b1; end
              2'd2: begin scl_o <= 1'b1; sda_o <= 1'b0; end
              default: begin scl_o <= 1'b0; sda_o <= 1'b0; end
            endcase
            if (qdone) begin
              q <= q + 2'd1;
              if (q == 2'd3) begin
                if (c_wr | c_rd) begin
                  state <= S_BYTE;
                  q     <= 2'd0;
                  bitn  <= 4'd0;
                end else if (c_sto) begin
                  state <= S_STOP;
                  q     <= 2'd0;
                end else begin
                  state <= S_IDLE;
                  tip   <= 1'b0;
                  iflag <= 1'b1;
                  hold  <= 1'b1;
                end
              end
            end
          end

          S_BYTE: begin
            case (q)
              2'd0: begin
                scl_o <= 1'b0;
                if (bitn == 4'd8)
                  sda_o <= c_wr ? 1'b1 : c_ack;
                else
                  sda_o <= c_wr ? shreg[7] : 1'b1;
              end
              2'd1: scl_o <= 1'b1;
              2'd2: ;
              default: scl_o <= 1'b0;
            endcase
            if (qdone) begin
              q <= q + 2'd1;
              if (q == 2'd2) begin
                if (c_wr && bitn == 4'd8) rxack <= sda_i;
                if (c_rd && bitn < 4'd8)  rxr   <= {rxr[6:0], sda_i};
              end
              if (q == 2'd3) begin
                bitn <= bitn + 4'd1;
                shreg <= {shreg[6:0], 1'b0};
                if (bitn == 4'd8) begin
                  if (c_sto) begin
                    state <= S_STOP;
                    q     <= 2'd0;
                  end else begin
                    state <= S_IDLE;
                    tip   <= 1'b0;
                    iflag <= 1'b1;
                    hold  <= 1'b1;
                  end
                end
              end
            end
          end

          S_STOP: begin
            case (q)
              2'd0: begin scl_o <= 1'b0; sda_o <= 1'b0; end
              2'd1: scl_o <= 1'b1;
              2'd2: sda_o <= 1'b1;
              default: ;
            endcase
            if (qdone) begin
              q <= q + 2'd1;
              if (q == 2'd2) begin
                state <= S_IDLE;
                q     <= 2'd0;
                tip   <= 1'b0;
                iflag <= 1'b1;
                hold  <= 1'b0;
              end
            end
          end

          default: state <= S_IDLE;
        endcase
      end
    end
  end

endmodule
