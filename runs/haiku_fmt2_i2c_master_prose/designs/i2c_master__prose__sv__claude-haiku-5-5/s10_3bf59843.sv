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
    IDLE, HOLD, RS_A, S_B, S_C, S_D,
    BQ0, BQ1, BQ2, BQ3, PA, PB, PC
  } state_t;

  state_t st;
  logic [15:0] prer;
  logic [15:0] cnt;
  logic        en, ien;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic [7:0]  txr, rxr, shreg;
  logic        tip, ifl, al, busy, rxack, held;
  logic [3:0]  bitcnt;
  logic        prev_scl, prev_sda;

  logic        dbit;
  logic        running, arb_en, wait_hi, done;
  logic        start_det, stop_det, lost_now, accept, bus_req;
  logic [7:0]  rd_mux;

  // ---------------- combinational helpers ----------------
  always_comb begin
    if (bitcnt == 4'd8)
      dbit = c_rd ? ~c_ack : 1'b1;
    else if (c_wr)
      dbit = shreg[7];
    else
      dbit = 1'b1;
  end

  always_comb begin
    scl_o = 1'b1;
    sda_o = 1'b1;
    case (st)
      IDLE: begin scl_o = 1'b1; sda_o = 1'b1; end
      HOLD: begin scl_o = 1'b0; sda_o = 1'b1; end
      RS_A: begin scl_o = 1'b0; sda_o = 1'b1; end
      S_B:  begin scl_o = 1'b1; sda_o = 1'b1; end
      S_C:  begin scl_o = 1'b1; sda_o = 1'b0; end
      S_D:  begin scl_o = 1'b0; sda_o = 1'b0; end
      BQ0:  begin scl_o = 1'b0; sda_o = dbit; end
      BQ1:  begin scl_o = 1'b1; sda_o = dbit; end
      BQ2:  begin scl_o = 1'b1; sda_o = dbit; end
      BQ3:  begin scl_o = 1'b0; sda_o = dbit; end
      PA:   begin scl_o = 1'b0; sda_o = 1'b0; end
      PB:   begin scl_o = 1'b1; sda_o = 1'b0; end
      PC:   begin scl_o = 1'b1; sda_o = 1'b1; end
      default: begin scl_o = 1'b1; sda_o = 1'b1; end
    endcase
  end

  always_comb begin
    running = !(st == IDLE || st == HOLD);
    arb_en  = running && !(st == PA || st == PB || st == PC);
    wait_hi = (st == S_B) || (st == BQ1) || (st == PB);
    done    = wait_hi ? (scl_i && (cnt == prer)) : (cnt == prer);
    start_det = scl_i && prev_scl && prev_sda && !sda_i;
    stop_det  = scl_i && prev_scl && !prev_sda && sda_i;
    lost_now  = arb_en && (stop_det ||
                  ((st == BQ2) && dbit && !sda_i && (c_wr != (bitcnt == 4'd8))));
    bus_req   = cyc_i && stb_i && !ack_o;
    accept    = bus_req && we_i && (adr_i == 3'd4) && en &&
                (dat_i[6] | dat_i[5] | dat_i[4]) && ((st == IDLE) || (st == HOLD));
  end

  always_comb begin
    case (adr_i)
      3'd0:    rd_mux = prer[7:0];
      3'd1:    rd_mux = prer[15:8];
      3'd2:    rd_mux = {en, ien, 6'b0};
      3'd3:    rd_mux = rxr;
      3'd4:    rd_mux = {rxack, busy, al, 3'b000, tip, ifl};
      default: rd_mux = 8'h00;
    endcase
  end

  always_comb begin
    inta_o = ifl & ien;
  end

  // ---------------- sequential logic ----------------
  always_ff @(posedge clk) begin
    if (rst) begin
      st      <= IDLE;
      prer    <= 16'hFFFF;
      en      <= 1'b0;
      ien     <= 1'b0;
      c_sta   <= 1'b0;
      c_sto   <= 1'b0;
      c_rd    <= 1'b0;
      c_wr    <= 1'b0;
      c_ack   <= 1'b0;
      txr     <= 8'h00;
      rxr     <= 8'h00;
      shreg   <= 8'h00;
      tip     <= 1'b0;
      ifl     <= 1'b0;
      al      <= 1'b0;
      busy    <= 1'b0;
      rxack   <= 1'b0;
      held    <= 1'b0;
      cnt     <= 16'd0;
      bitcnt  <= 4'd0;
      prev_scl <= 1'b1;
      prev_sda <= 1'b1;
      ack_o   <= 1'b0;
      dat_o   <= 8'h00;
    end else begin
      prev_scl <= scl_i;
      prev_sda <= sda_i;
      ack_o    <= 1'b0;

      if (start_det)
        busy <= 1'b1;
      else if (stop_det)
        busy <= 1'b0;

      // ----- register access -----
      if (bus_req) begin
        ack_o <= 1'b1;
        dat_o <= rd_mux;
        case (adr_i)
          3'd0: if (we_i) prer[7:0]  <= dat_i;
          3'd1: if (we_i) prer[15:8] <= dat_i;
          3'd2: if (we_i) begin
                  en  <= dat_i[7];
                  ien <= dat_i[6];
                end
          3'd3: if (we_i) txr <= dat_i;
          3'd4: if (we_i && dat_i[0]) ifl <= 1'b0;
          default: ;
        endcase
      end

      // ----- command acceptance -----
      if (accept) begin
        c_sta <= dat_i[7];
        c_sto <= dat_i[6];
        c_rd  <= dat_i[5];
        c_wr  <= dat_i[4];
        c_ack <= dat_i[3];
        tip   <= dat_i[5] | dat_i[4];
        if (dat_i[7]) al <= 1'b0;
        shreg  <= txr;
        bitcnt <= 4'd0;
        cnt    <= 16'd0;
        if (dat_i[7])
          st <= held ? RS_A : S_B;
        else if (dat_i[5] | dat_i[4])
          st <= BQ0;
        else
          st <= PA;
      end

      // ----- command execution -----
      if (lost_now) begin
        st   <= IDLE;
        held <= 1'b0;
        tip  <= 1'b0;
        al   <= 1'b1;
        ifl  <= 1'b1;
        cnt  <= 16'd0;
      end else if (running) begin
        if (done || (wait_hi && !scl_i))
          cnt <= 16'd0;
        else
          cnt <= cnt + 16'd1;

        if (done) begin
          case (st)
            RS_A: st <= S_B;
            S_B:  st <= S_C;
            S_C:  st <= S_D;
            S_D: begin
              bitcnt <= 4'd0;
              if (c_wr | c_rd)
                st <= BQ0;
              else if (c_sto)
                st <= PA;
              else begin
                st   <= HOLD;
                held <= 1'b1;
                tip  <= 1'b0;
                ifl  <= 1'b1;
              end
            end
            BQ0: st <= BQ1;
            BQ1: st <= BQ2;
            BQ2: begin
              st <= BQ3;
              if (bitcnt == 4'd8)
                rxack <= sda_i;
              else if (c_rd)
                shreg <= {shreg[6:0], sda_i};
            end
            BQ3: begin
              if (bitcnt == 4'd8) begin
                if (c_rd)
                  rxr <= shreg;
                if (c_sto) begin
                  st <= PA;
                end else begin
                  st   <= HOLD;
                  held <= 1'b1;
                  tip  <= 1'b0;
                  ifl  <= 1'b1;
                end
              end else begin
                bitcnt <= bitcnt + 4'd1;
                st     <= BQ0;
                if (c_wr)
                  shreg <= {shreg[6:0], 1'b0};
              end
            end
            PA: st <= PB;
            PB: st <= PC;
            PC: begin
              st   <= IDLE;
              held <= 1'b0;
              tip  <= 1'b0;
              ifl  <= 1'b1;
            end
            default: st <= IDLE;
          endcase
        end
      end
    end
  end

endmodule
