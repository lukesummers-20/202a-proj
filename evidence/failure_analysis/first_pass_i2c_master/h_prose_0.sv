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

  typedef enum logic [1:0] {S_IDLE = 2'd0, S_START = 2'd1, S_BYTE = 2'd2, S_STOP = 2'd3} st_t;

  st_t          st;
  logic [15:0]  prer;
  logic         en, ien;
  logic [7:0]   txr, rxr;
  logic         c_sto, c_rd, c_wr, c_ack;
  logic         rxack, busy, al, tip, iflag;
  logic [2:0]   q;        // quarter index within a cell
  logic [3:0]   bitn;     // 0..7 data bits, 8 = ack cell
  logic [15:0]  pc;       // clock-cycle counter within a quarter
  logic         prev_scl, prev_sda;
  logic         hold_scl, hold_sda;
  logic         cur_scl, cur_sda;
  logic         dv;
  logic         qdone;
  logic         acc, wr_cr, cmd_go, iack;
  logic         al_chk, al_data, al_stop, al_now;
  logic         bus_start, bus_stop;
  logic [7:0]   sr;

  assign acc      = cyc_i & stb_i & ~ack_o;
  assign wr_cr    = acc & we_i & (adr_i == 3'd4);
  assign cmd_go   = wr_cr & en & (st == S_IDLE) &
                    (dat_i[7] | dat_i[6] | dat_i[5] | dat_i[4]);
  assign iack     = wr_cr & dat_i[0];
  assign sr       = {rxack, busy, al, 3'b000, tip, iflag};
  assign inta_o   = iflag & ien;
  assign scl_o    = cur_scl;
  assign sda_o    = cur_sda;

  assign dv       = bitn[3] ? (c_wr | c_ack) : (c_wr ? txr[~bitn[2:0]] : 1'b1);
  assign al_chk   = bitn[3] ? c_rd : c_wr;
  assign al_data  = (st == S_BYTE) && (q == 3'd2) && qdone && al_chk && dv && ~sda_i;
  assign al_stop  = (st == S_START || st == S_BYTE) && prev_scl && scl_i && ~prev_sda && sda_i;
  assign al_now   = al_data | al_stop;
  assign bus_start = prev_scl && scl_i && prev_sda && ~sda_i;
  assign bus_stop  = prev_scl && scl_i && ~prev_sda && sda_i;

  // Line levels for the current state (hold values when idle)
  always_comb begin
    cur_scl = hold_scl;
    cur_sda = hold_sda;
    case (st)
      S_START: begin
        case (q)
          3'd0:    begin cur_scl = 1'b0; cur_sda = 1'b1; end
          3'd1,
          3'd2:    begin cur_scl = 1'b1; cur_sda = 1'b1; end
          3'd3:    begin cur_scl = 1'b1; cur_sda = 1'b0; end
          default: begin cur_scl = 1'b0; cur_sda = 1'b0; end
        endcase
      end
      S_BYTE: begin
        cur_scl = (q == 3'd1) || (q == 3'd2);
        cur_sda = dv;
      end
      S_STOP: begin
        case (q)
          3'd0:    begin cur_scl = 1'b0; cur_sda = 1'b0; end
          3'd1,
          3'd2:    begin cur_scl = 1'b1; cur_sda = 1'b0; end
          default: begin cur_scl = 1'b1; cur_sda = 1'b1; end
        endcase
      end
      default: ;
    endcase
  end

  // Quarter completion: quarter lasts P = prer+1 cycles; in the high-wait
  // quarter the core waits for the clock line to be seen high.
  always_comb begin
    if ((st == S_START || st == S_BYTE) && q == 3'd1)
      qdone = (pc == prer) && scl_i;
    else
      qdone = (pc == prer);
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      prer      <= 16'hFFFF;
      en        <= 1'b0;
      ien       <= 1'b0;
      txr       <= 8'h00;
      rxr       <= 8'h00;
      c_sto     <= 1'b0;
      c_rd      <= 1'b0;
      c_wr      <= 1'b0;
      c_ack     <= 1'b0;
      rxack     <= 1'b0;
      busy      <= 1'b0;
      al        <= 1'b0;
      tip       <= 1'b0;
      iflag     <= 1'b0;
      st        <= S_IDLE;
      q         <= 3'd0;
      bitn      <= 4'd0;
      pc        <= 16'd0;
      prev_scl  <= 1'b1;
      prev_sda  <= 1'b1;
      hold_scl  <= 1'b1;
      hold_sda  <= 1'b1;
      ack_o     <= 1'b0;
      dat_o     <= 8'h00;
    end else begin
      ack_o    <= acc;
      hold_scl <= cur_scl;
      hold_sda <= cur_sda;
      prev_scl <= scl_i;
      prev_sda <= sda_i;

      // Bus access
      if (acc) begin
        case (adr_i)
          3'd0:    dat_o <= prer[7:0];
          3'd1:    dat_o <= prer[15:8];
          3'd2:    dat_o <= {en, ien, 6'b000000};
          3'd3:    dat_o <= rxr;
          3'd4:    dat_o <= sr;
          default: dat_o <= 8'h00;
        endcase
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
        end
      end

      // Interrupt acknowledge
      if (iack) iflag <= 1'b0;

      // Command latch
      if (cmd_go) begin
        c_sto <= dat_i[6];
        c_rd  <= dat_i[5];
        c_wr  <= dat_i[4];
        c_ack <= dat_i[3];
        tip   <= dat_i[5] | dat_i[4];
        if (dat_i[7]) al <= 1'b0;
      end

      // Bus busy tracking
      if (bus_start) busy <= 1'b1;
      else if (bus_stop) busy <= 1'b0;

      // Quarter counter
      if (st == S_IDLE || qdone) pc <= 16'd0;
      else if (pc != prer) pc <= pc + 16'd1;

      // Sequencer
      if (al_now) begin
        st       <= S_IDLE;
        tip      <= 1'b0;
        al       <= 1'b1;
        iflag    <= 1'b1;
        hold_scl <= 1'b1;
        hold_sda <= 1'b1;
      end else begin
        case (st)
          S_IDLE: begin
            if (cmd_go) begin
              q    <= 3'd0;
              bitn <= 4'd0;
              if (dat_i[7])                st <= S_START;
              else if (dat_i[5] | dat_i[4]) st <= S_BYTE;
              else                          st <= S_STOP;
            end
          end

          S_START: begin
            if (qdone) begin
              if (q == 3'd4) begin
                st   <= S_BYTE;
                q    <= 3'd0;
                bitn <= 4'd0;
              end else begin
                q <= q + 3'd1;
              end
            end
          end

          S_BYTE: begin
            if (qdone) begin
              if (q == 3'd2) begin
                if (c_rd && !bitn[3]) rxr <= {rxr[6:0], sda_i};
                if (c_wr && bitn[3]) rxack <= sda_i;
                q <= 3'd3;
              end else if (q == 3'd3) begin
                q <= 3'd0;
                if (bitn[3]) begin
                  iflag <= 1'b1;
                  tip   <= 1'b0;
                  if (c_sto) st <= S_STOP;
                  else       st <= S_IDLE;
                end else begin
                  bitn <= bitn + 4'd1;
                end
              end else begin
                q <= q + 3'd1;
              end
            end
          end

          S_STOP: begin
            if (qdone) begin
              if (q == 3'd3) begin
                st    <= S_IDLE;
                iflag <= 1'b1;
                tip   <= 1'b0;
              end else begin
                q <= q + 3'd1;
              end
            end
          end

          default: st <= S_IDLE;
        endcase
      end
    end
  end

endmodule
