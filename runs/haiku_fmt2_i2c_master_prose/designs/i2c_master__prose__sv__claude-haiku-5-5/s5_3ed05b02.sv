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

  typedef enum logic [2:0] {
    ST_IDLE  = 3'd0,
    ST_START = 3'd1,
    ST_WBIT  = 3'd2,
    ST_WACK  = 3'd3,
    ST_RBIT  = 3'd4,
    ST_RACK  = 3'd5,
    ST_STOP  = 3'd6
  } st_t;

  logic [15:0] prer;
  logic        en, ien;
  logic [7:0]  txr, rxr;
  logic        if_f, al, tip, busy, rxack;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic        held;
  st_t         st;
  logic [2:0]  bitcnt;
  logic [1:0]  qtr;
  logic [15:0] cnt;
  logic        scl_p, sda_p;
  logic        access, mid, scl_n, sda_n, wt, adv;
  logic        start_det, stop_det, lost, cmd_acc;

  assign access = cyc_i & stb_i & ~ack_o;
  assign mid    = (qtr == 2'd1) | (qtr == 2'd2);

  always_comb begin
    start_det = sda_p & ~sda_i & scl_i & scl_p;
    stop_det  = ~sda_p & sda_i & scl_i & scl_p;

    scl_n = 1'b1;
    sda_n = 1'b1;
    case (st)
      ST_IDLE: begin
        scl_n = ~held;
        sda_n = 1'b1;
      end
      ST_START: begin
        case (qtr)
          2'd0:    begin scl_n = ~held; sda_n = 1'b1; end
          2'd1:    begin scl_n = 1'b1;  sda_n = held;  end
          2'd2:    begin scl_n = 1'b1;  sda_n = 1'b0;  end
          default: begin scl_n = 1'b0;  sda_n = 1'b0;  end
        endcase
      end
      ST_WBIT: begin
        scl_n = mid;
        sda_n = txr[bitcnt];
      end
      ST_WACK: begin
        scl_n = mid;
        sda_n = 1'b1;
      end
      ST_RBIT: begin
        scl_n = mid;
        sda_n = 1'b1;
      end
      ST_RACK: begin
        scl_n = mid;
        sda_n = c_ack;
      end
      ST_STOP: begin
        case (qtr)
          2'd0:    begin scl_n = 1'b0; sda_n = 1'b0; end
          2'd1,
          2'd2:    begin scl_n = 1'b1; sda_n = 1'b0; end
          default: begin scl_n = 1'b1; sda_n = 1'b1; end
        endcase
      end
      default: begin
        scl_n = 1'b1;
        sda_n = 1'b1;
      end
    endcase

    // A high phase is only counted while the bus clock is actually high
    wt  = (st != ST_IDLE) && scl_n && !scl_i;
    adv = (st != ST_IDLE) && !wt && (cnt == prer);

    lost = ((st != ST_IDLE) && (st != ST_STOP) && stop_det) ||
           (adv && (qtr == 2'd2) && ((st == ST_WBIT) || (st == ST_RACK)) &&
            sda_n && !sda_i);

    cmd_acc = access && we_i && (adr_i == 3'd4) && en &&
              (dat_i[6] | dat_i[5] | dat_i[4]);

    inta_o = if_f & ien;
  end

  // Output lines: open-drain semantics, 0 = pull low, 1 = release
  always_comb begin
    scl_o = scl_n;
    sda_o = sda_n;
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      prer   <= 16'hFFFF;
      en     <= 1'b0;
      ien    <= 1'b0;
      txr    <= 8'h00;
      rxr    <= 8'h00;
      if_f   <= 1'b0;
      al     <= 1'b0;
      tip    <= 1'b0;
      busy   <= 1'b0;
      rxack  <= 1'b0;
      c_sta  <= 1'b0;
      c_sto  <= 1'b0;
      c_rd   <= 1'b0;
      c_wr   <= 1'b0;
      c_ack  <= 1'b0;
      held   <= 1'b0;
      st     <= ST_IDLE;
      bitcnt <= 3'd0;
      qtr    <= 2'd0;
      cnt    <= 16'd0;
      scl_p  <= 1'b1;
      sda_p  <= 1'b1;
      ack_o  <= 1'b0;
      dat_o  <= 8'h00;
    end else begin
      scl_p <= scl_i;
      sda_p <= sda_i;
      ack_o <= access;

      // Register access
      if (access) begin
        if (we_i) begin
          case (adr_i)
            3'd0: prer[7:0]  <= dat_i;
            3'd1: prer[15:8] <= dat_i;
            3'd2: begin
              en  <= dat_i[7];
              ien <= dat_i[6];
            end
            3'd3: txr <= dat_i;
            3'd4: if (dat_i[0]) if_f <= 1'b0;
            default: ;
          endcase
        end else begin
          case (adr_i)
            3'd0:    dat_o <= prer[7:0];
            3'd1:    dat_o <= prer[15:8];
            3'd2:    dat_o <= {en, ien, 6'b000000};
            3'd3:    dat_o <= rxr;
            3'd4:    dat_o <= {rxack, busy, al, 3'b000, tip, if_f};
            default: dat_o <= 8'h00;
          endcase
        end
      end

      // Bit-level sequencer
      if (lost) begin
        st   <= ST_IDLE;
        held <= 1'b0;
        al   <= 1'b1;
        if_f <= 1'b1;
        tip  <= 1'b0;
        qtr  <= 2'd0;
        cnt  <= 16'd0;
      end else if (adv) begin
        cnt <= 16'd0;
        if (qtr != 2'd3) begin
          qtr <= qtr + 2'd1;
          // sampling points
          if (qtr == 2'd2) begin
            if (st == ST_WACK) rxack <= sda_i;
            if (st == ST_RBIT) rxr   <= {rxr[6:0], sda_i};
          end
        end else begin
          qtr <= 2'd0;
          case (st)
            ST_START: begin
              held <= 1'b1;
              if (c_wr) begin
                st     <= ST_WBIT;
                bitcnt <= 3'd7;
              end else if (c_rd) begin
                st     <= ST_RBIT;
                bitcnt <= 3'd7;
              end else if (c_sto) begin
                st <= ST_STOP;
              end else begin
                st   <= ST_IDLE;
                tip  <= 1'b0;
                if_f <= 1'b1;
              end
            end
            ST_WBIT: begin
              if (bitcnt == 3'd0) st <= ST_WACK;
              else bitcnt <= bitcnt - 3'd1;
            end
            ST_WACK: begin
              if (c_sto) begin
                st <= ST_STOP;
              end else begin
                st   <= ST_IDLE;
                tip  <= 1'b0;
                if_f <= 1'b1;
                held <= 1'b1;
              end
            end
            ST_RBIT: begin
              if (bitcnt == 3'd0) st <= ST_RACK;
              else bitcnt <= bitcnt - 3'd1;
            end
            ST_RACK: begin
              if (c_sto) begin
                st <= ST_STOP;
              end else begin
                st   <= ST_IDLE;
                tip  <= 1'b0;
                if_f <= 1'b1;
                held <= 1'b1;
              end
            end
            ST_STOP: begin
              st   <= ST_IDLE;
              tip  <= 1'b0;
              if_f <= 1'b1;
              held <= 1'b0;
            end
            default: st <= ST_IDLE;
          endcase
        end
      end else if ((st != ST_IDLE) && !wt) begin
        cnt <= cnt + 16'd1;
      end else if (st == ST_IDLE) begin
        cnt <= 16'd0;
      end

      // Command acceptance (only when idle)
      if (cmd_acc) begin
        c_sta  <= dat_i[7];
        c_sto  <= dat_i[6];
        c_rd   <= dat_i[5];
        c_wr   <= dat_i[4];
        c_ack  <= dat_i[3];
        tip    <= dat_i[5] | dat_i[4];
        if (dat_i[7]) al <= 1'b0;
        qtr    <= 2'd0;
        cnt    <= 16'd0;
        if (dat_i[7]) begin
          st <= ST_START;
        end else if (dat_i[4]) begin
          st     <= ST_WBIT;
          bitcnt <= 3'd7;
        end else if (dat_i[5]) begin
          st     <= ST_RBIT;
          bitcnt <= 3'd7;
        end else begin
          st <= ST_STOP;
        end
      end

      // Bus busy tracking (observed on the bus)
      if (start_det) busy <= 1'b1;
      else if (stop_det) busy <= 1'b0;
    end
  end

endmodule
