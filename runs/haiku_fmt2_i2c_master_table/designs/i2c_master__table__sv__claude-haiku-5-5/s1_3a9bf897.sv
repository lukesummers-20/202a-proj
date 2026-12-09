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
    IDLE, RSTA0, RSTA1, STA2, STA3,
    BIT0, BIT1, BIT2, BIT3,
    STO0, STO1, STO2
  } st_t;

  st_t st;

  logic [15:0] prer;
  logic        en, ien;
  logic [7:0]  txr, rxr, txsh, rxsh;
  logic [15:0] qcnt;
  logic [3:0]  bitcnt;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic        rxack, busy, al, tip, irq, bus_held;
  logic        prev_sda;
  logic [7:0]  dat_q;
  logic        ack_q;

  logic        acc, cmd_go;
  logic [7:0]  rd_mux;
  logic        bitsda, scl_hi, wait_ok, send_one, stop_gen, stop_det, arb;

  // access detection: an access is seen while cyc/stb high and ack not already raised
  always_comb begin
    acc    = cyc_i && stb_i && !ack_o;
    cmd_go = acc && we_i && (adr_i == 3'd4) && en &&
             (dat_i[6] || dat_i[5] || dat_i[4]);
  end

  // read multiplexer
  always_comb begin
    case (adr_i)
      3'd0:    rd_mux = prer[7:0];
      3'd1:    rd_mux = prer[15:8];
      3'd2:    rd_mux = {en, ien, 6'b0};
      3'd3:    rd_mux = rxr;
      3'd4:    rd_mux = {rxack, busy, al, 3'b0, tip, irq};
      default: rd_mux = 8'h00;
    endcase
  end

  // bit-level data value driven during a byte slot
  always_comb begin
    if (bitcnt < 4'd8)
      bitsda = c_wr ? txsh[7] : 1'b1;
    else
      bitsda = c_wr ? 1'b1 : c_ack;
  end

  // line drive, derived from engine state
  always_comb begin
    case (st)
      IDLE:    begin scl_o = ~bus_held; sda_o = 1'b1; end
      RSTA0:   begin scl_o = 1'b0; sda_o = 1'b1; end
      RSTA1:   begin scl_o = 1'b1; sda_o = 1'b1; end
      STA2:    begin scl_o = 1'b1; sda_o = 1'b0; end
      STA3:    begin scl_o = 1'b0; sda_o = 1'b0; end
      BIT0:    begin scl_o = 1'b0; sda_o = bitsda; end
      BIT1:    begin scl_o = 1'b1; sda_o = bitsda; end
      BIT2:    begin scl_o = 1'b1; sda_o = bitsda; end
      BIT3:    begin scl_o = 1'b0; sda_o = bitsda; end
      STO0:    begin scl_o = 1'b0; sda_o = 1'b0; end
      STO1:    begin scl_o = 1'b1; sda_o = 1'b0; end
      STO2:    begin scl_o = 1'b1; sda_o = 1'b1; end
      default: begin scl_o = 1'b1; sda_o = 1'b1; end
    endcase
  end

  // clock-stretch handling: states with clock released wait for scl_i high
  always_comb begin
    scl_hi  = (st == RSTA1) || (st == STA2) || (st == BIT1) ||
              (st == BIT2) || (st == STO1)  || (st == STO2);
    wait_ok = !scl_hi || scl_i;
  end

  always_comb begin
    send_one = (c_wr && (bitcnt < 4'd8) && txsh[7]) ||
               (c_rd && (bitcnt == 4'd8) && c_ack);
    stop_gen = (st == STO0) || (st == STO1) || (st == STO2);
    stop_det = scl_i && !prev_sda && sda_i;
    arb      = (st != IDLE) &&
               ( (!stop_gen && stop_det) ||
                 (st == BIT2 && wait_ok && (qcnt == 16'd0) && send_one && !sda_i) );
  end

  assign dat_o  = dat_q;
  assign ack_o_dummy = 1'b0;

  always_comb begin
    inta_o = irq && ien;
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      prer     <= 16'hFFFF;
      en       <= 1'b0;
      ien      <= 1'b0;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      txsh     <= 8'h00;
      rxsh     <= 8'h00;
      qcnt     <= 16'd0;
      bitcnt   <= 4'd0;
      c_sta    <= 1'b0;
      c_sto    <= 1'b0;
      c_rd     <= 1'b0;
      c_wr     <= 1'b0;
      c_ack    <= 1'b0;
      rxack    <= 1'b0;
      busy     <= 1'b0;
      al       <= 1'b0;
      tip      <= 1'b0;
      irq      <= 1'b0;
      bus_held <= 1'b0;
      prev_sda <= 1'b1;
      dat_q    <= 8'h00;
      ack_o    <= 1'b0;
      st       <= IDLE;
    end else begin
      prev_sda <= sda_i;
      ack_o    <= acc;

      // bus START / STOP monitoring
      if (scl_i && prev_sda && !sda_i)
        busy <= 1'b1;
      else if (scl_i && !prev_sda && sda_i)
        busy <= 1'b0;

      // register bus access
      if (acc) begin
        dat_q <= rd_mux;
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
              if (dat_i[0]) irq <= 1'b0;
            end
            default: ;
          endcase
        end
      end

      // command start
      if (cmd_go) begin
        c_sta  <= dat_i[7];
        c_sto  <= dat_i[6];
        c_rd   <= dat_i[5];
        c_wr   <= dat_i[4];
        c_ack  <= dat_i[3];
        txsh   <= txr;
        bitcnt <= 4'd0;
        qcnt   <= prer;
        if (dat_i[5] || dat_i[4]) tip <= 1'b1;
        if (dat_i[7]) al <= 1'b0;
        if (dat_i[7])
          st <= bus_held ? RSTA0 : RSTA1;
        else if (dat_i[5] || dat_i[4])
          st <= BIT0;
        else
          st <= STO0;
      end
      // engine
      else if (st != IDLE) begin
        if (arb) begin
          st       <= IDLE;
          bus_held <= 1'b0;
          al       <= 1'b1;
          tip      <= 1'b0;
          irq      <= 1'b1;
        end else if (wait_ok) begin
          if (qcnt != 16'd0) begin
            qcnt <= qcnt - 16'd1;
          end else begin
            qcnt <= prer;
            case (st)
              RSTA0: st <= RSTA1;
              RSTA1: st <= STA2;
              STA2: begin
                st       <= STA3;
                bus_held <= 1'b1;
              end
              STA3: st <= BIT0;
              BIT0: st <= BIT1;
              BIT1: st <= BIT2;
              BIT2: begin
                st <= BIT3;
                if (bitcnt < 4'd8) begin
                  if (c_wr)
                    txsh <= {txsh[6:0], 1'b0};
                  else
                    rxsh <= {rxsh[6:0], sda_i};
                end else begin
                  if (c_wr) rxack <= sda_i;
                end
              end
              BIT3: begin
                if (bitcnt == 4'd8) begin
                  if (c_rd) rxr <= rxsh;
                  bus_held <= 1'b1;
                  if (c_sto) begin
                    st <= STO0;
                  end else begin
                    st  <= IDLE;
                    tip <= 1'b0;
                    irq <= 1'b1;
                  end
                end else begin
                  bitcnt <= bitcnt + 4'd1;
                  st     <= BIT0;
                end
              end
              STO0: st <= STO1;
              STO1: st <= STO2;
              STO2: begin
                st       <= IDLE;
                bus_held <= 1'b0;
                tip      <= 1'b0;
                irq      <= 1'b1;
              end
              default: st <= IDLE;
            endcase
          end
        end
      end
    end
  end

endmodule
