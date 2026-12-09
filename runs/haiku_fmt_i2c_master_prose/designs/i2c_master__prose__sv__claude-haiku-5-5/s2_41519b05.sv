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

  typedef enum logic [1:0] {
    S_IDLE  = 2'd0,
    S_START = 2'd1,
    S_BYTE  = 2'd2,
    S_STOP  = 2'd3
  } state_t;

  state_t      st;
  logic [1:0]  qtr;
  logic [3:0]  bitcnt;
  logic [15:0] prer;
  logic        ctr_en;
  logic        ctr_ien;
  logic [7:0]  txr;
  logic [7:0]  rxr;
  logic [7:0]  shreg;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic        rxack;
  logic        busy;
  logic        al;
  logic        tip;
  logic        iflag;
  logic        bus_held;
  logic [15:0] cnt;
  logic        sda_prev, scl_prev;
  logic [7:0]  rd_val;
  logic        bus_access, cr_wr, cmd_go, iack_w;
  logic        can_adv, tick, start_det, stop_det, al_cond, al_event;

  // ---------------- bus-level decode ----------------
  assign bus_access = cyc_i && stb_i && !ack_o;
  assign cr_wr      = bus_access && we_i && (adr_i == 3'd4);
  assign iack_w     = cr_wr && dat_i[0];
  assign cmd_go     = cr_wr && ctr_en && (dat_i[6] || dat_i[5] || dat_i[4]);

  // ---------------- timing ----------------
  // counter advances while the clock is low, or while the released clock is seen high
  assign can_adv = !scl_o || scl_i;
  assign tick    = can_adv && (cnt == prer);

  // ---------------- bus condition detection ----------------
  assign start_det = scl_i && scl_prev && !sda_i && sda_prev;
  assign stop_det  = scl_i && scl_prev && sda_i && !sda_prev;

  // arbitration loss on a released data bit (write data 1 or own NACK after read)
  assign al_cond = (st == S_BYTE) && (qtr == 2'd3) && tick &&
                   ((c_wr && !bitcnt[3] && shreg[7] && !sda_i) ||
                    (c_rd &&  bitcnt[3] && c_ack && !sda_i));

  assign al_event = (st != S_IDLE) && ((stop_det && (st != S_STOP)) || al_cond);

  assign inta_o = iflag && ctr_ien;

  // ---------------- line drive (combinational from state) ----------------
  always_comb begin
    scl_o = 1'b1;
    sda_o = 1'b1;
    case (st)
      S_IDLE: begin
        scl_o = !bus_held;
        sda_o = 1'b1;
      end
      S_START: begin
        case (qtr)
          2'd0: begin scl_o = !bus_held; sda_o = 1'b1; end
          2'd1: begin scl_o = 1'b1;      sda_o = 1'b1; end
          2'd2: begin scl_o = 1'b1;      sda_o = 1'b0; end
          default: begin scl_o = 1'b0;   sda_o = 1'b0; end
        endcase
      end
      S_BYTE: begin
        scl_o = qtr[1];
        if (bitcnt[3])
          sda_o = c_wr ? 1'b1 : c_ack;
        else
          sda_o = c_wr ? shreg[7] : 1'b1;
      end
      S_STOP: begin
        case (qtr)
          2'd0: begin scl_o = 1'b0; sda_o = 1'b0; end
          2'd1: begin scl_o = 1'b1; sda_o = 1'b0; end
          default: begin scl_o = 1'b1; sda_o = 1'b1; end
        endcase
      end
      default: begin
        scl_o = 1'b1;
        sda_o = 1'b1;
      end
    endcase
  end

  // ---------------- register read mux ----------------
  always_comb begin
    case (adr_i)
      3'd0:    rd_val = prer[7:0];
      3'd1:    rd_val = prer[15:8];
      3'd2:    rd_val = {ctr_en, ctr_ien, 6'd0};
      3'd3:    rd_val = rxr;
      3'd4:    rd_val = {rxack, busy, al, 3'b000, tip, iflag};
      default: rd_val = 8'd0;
    endcase
  end

  // ---------------- sequential logic ----------------
  always_ff @(posedge clk) begin
    if (rst) begin
      st       <= S_IDLE;
      qtr      <= 2'd0;
      bitcnt   <= 4'd0;
      prer     <= 16'hFFFF;
      ctr_en   <= 1'b0;
      ctr_ien  <= 1'b0;
      txr      <= 8'd0;
      rxr      <= 8'd0;
      shreg    <= 8'd0;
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
      cnt      <= 16'd0;
      sda_prev <= 1'b1;
      scl_prev <= 1'b1;
      ack_o    <= 1'b0;
      dat_o    <= 8'd0;
    end else begin
      sda_prev <= sda_i;
      scl_prev <= scl_i;

      // bus access handshake and register writes
      ack_o <= 1'b0;
      if (bus_access) begin
        ack_o <= 1'b1;
        dat_o <= rd_val;
        if (we_i) begin
          case (adr_i)
            3'd0: prer[7:0]  <= dat_i;
            3'd1: prer[15:8] <= dat_i;
            3'd2: begin
              ctr_en  <= dat_i[7];
              ctr_ien <= dat_i[6];
            end
            3'd3: txr <= dat_i;
            default: ;
          endcase
        end
      end

      // bus busy tracking
      if (stop_det)
        busy <= 1'b0;
      else if (start_det)
        busy <= 1'b1;

      // interrupt flag clear (may be overridden by completion below)
      if (iack_w)
        iflag <= 1'b0;

      // bit timing counter
      if (st == S_IDLE || tick)
        cnt <= 16'd0;
      else if (can_adv)
        cnt <= cnt + 16'd1;

      // command sequencer
      if (al_event) begin
        al       <= 1'b1;
        iflag    <= 1'b1;
        tip      <= 1'b0;
        st       <= S_IDLE;
        bus_held <= 1'b0;
      end else if (cmd_go) begin
        if (dat_i[7]) al <= 1'b0;
        c_sta  <= dat_i[7];
        c_sto  <= dat_i[6];
        c_rd   <= dat_i[5];
        c_wr   <= dat_i[4];
        c_ack  <= dat_i[3];
        shreg  <= txr;
        tip    <= 1'b1;
        qtr    <= 2'd0;
        bitcnt <= 4'd0;
        if (dat_i[7])
          st <= S_START;
        else if (dat_i[5] || dat_i[4])
          st <= S_BYTE;
        else
          st <= S_STOP;
      end else if ((st != S_IDLE) && tick) begin
        case (st)
          S_START: begin
            if (qtr != 2'd3) begin
              qtr <= qtr + 2'd1;
            end else begin
              qtr <= 2'd0;
              if (c_wr || c_rd) begin
                st     <= S_BYTE;
                bitcnt <= 4'd0;
              end else if (c_sto) begin
                st <= S_STOP;
              end else begin
                st       <= S_IDLE;
                bus_held <= 1'b1;
                tip      <= 1'b0;
                iflag    <= 1'b1;
              end
            end
          end

          S_BYTE: begin
            if (qtr != 2'd3) begin
              qtr <= qtr + 2'd1;
            end else begin
              qtr <= 2'd0;
              if (!bitcnt[3]) begin
                shreg  <= {shreg[6:0], sda_i};
                if (c_rd) rxr <= {shreg[6:0], sda_i};
                bitcnt <= bitcnt + 4'd1;
              end else begin
                if (c_wr) rxack <= sda_i;
                if (c_sto) begin
                  st <= S_STOP;
                end else begin
                  st       <= S_IDLE;
                  bus_held <= 1'b1;
                  tip      <= 1'b0;
                  iflag    <= 1'b1;
                end
              end
            end
          end

          S_STOP: begin
            if (qtr != 2'd2) begin
              qtr <= qtr + 2'd1;
            end else begin
              st       <= S_IDLE;
              bus_held <= 1'b0;
              tip      <= 1'b0;
              iflag    <= 1'b1;
            end
          end

          default: st <= S_IDLE;
        endcase
      end
    end
  end

endmodule
