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
    S_IDLE, S_HOLD, S_PRE, S_START, S_BIT, S_ACK, S_STOP
  } state_t;

  // registers
  logic [15:0] prer;
  logic        ctr_en, ctr_ien;
  logic [7:0]  txr, rxr, shreg, rsh;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic        tip, ifl, al, busy, rxack;
  state_t      st;
  logic [1:0]  q;
  logic [3:0]  bc;
  logic [15:0] cnt;
  logic        sda_q;

  // combinational helpers
  logic        acc, accept, hold_s, tick, start_det, stop_det;
  logic        scl_n, sda_n;
  logic [7:0]  rmux;

  always_comb begin
    acc      = cyc_i & stb_i & ~ack_o;
    accept   = acc & we_i & (adr_i == 3'd4) & ctr_en & ~tip &
               (dat_i[6] | dat_i[5] | dat_i[4]);
    hold_s   = scl_o & ~scl_i;
    tick     = ~hold_s & (cnt == prer);
    start_det = sda_q & ~sda_i & scl_i;
    stop_det  = ~sda_q & sda_i & scl_i;
  end

  always_comb begin
    case (adr_i)
      3'd0:    rmux = prer[7:0];
      3'd1:    rmux = prer[15:8];
      3'd2:    rmux = {ctr_en, ctr_ien, 6'b0};
      3'd3:    rmux = rxr;
      3'd4:    rmux = {rxack, busy, al, 3'b000, tip, ifl};
      default: rmux = 8'h00;
    endcase
  end

  // desired line levels for the current state and quarter
  always_comb begin
    scl_n = 1'b1;
    sda_n = 1'b1;
    case (st)
      S_IDLE: begin
        scl_n = 1'b1; sda_n = 1'b1;
      end
      S_HOLD: begin
        scl_n = 1'b0; sda_n = sda_o;
      end
      S_PRE: begin
        scl_n = 1'b0; sda_n = 1'b1;
      end
      S_START: begin
        case (q)
          2'd0: begin scl_n = scl_o; sda_n = 1'b1; end
          2'd1: begin scl_n = 1'b1;  sda_n = 1'b1; end
          2'd2: begin scl_n = 1'b1;  sda_n = 1'b0; end
          default: begin scl_n = 1'b0; sda_n = 1'b0; end
        endcase
      end
      S_BIT: begin
        scl_n = (q == 2'd1) | (q == 2'd2);
        sda_n = c_rd ? 1'b1 : shreg[7];
      end
      S_ACK: begin
        scl_n = (q == 2'd1) | (q == 2'd2);
        sda_n = c_rd ? c_ack : 1'b1;
      end
      S_STOP: begin
        case (q)
          2'd0: begin scl_n = 1'b0; sda_n = 1'b0; end
          2'd1: begin scl_n = 1'b1; sda_n = 1'b0; end
          default: begin scl_n = 1'b1; sda_n = 1'b1; end
        endcase
      end
      default: begin
        scl_n = 1'b1; sda_n = 1'b1;
      end
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      prer    <= 16'hFFFF;
      ctr_en  <= 1'b0;
      ctr_ien <= 1'b0;
      txr     <= 8'h00;
      rxr     <= 8'h00;
      shreg   <= 8'h00;
      rsh     <= 8'h00;
      c_sta   <= 1'b0;
      c_sto   <= 1'b0;
      c_rd    <= 1'b0;
      c_wr    <= 1'b0;
      c_ack   <= 1'b0;
      tip     <= 1'b0;
      ifl     <= 1'b0;
      al      <= 1'b0;
      busy    <= 1'b0;
      rxack   <= 1'b0;
      st      <= S_IDLE;
      q       <= 2'd0;
      bc      <= 4'd0;
      cnt     <= 16'd0;
      sda_q   <= 1'b1;
      scl_o   <= 1'b1;
      sda_o   <= 1'b1;
      ack_o   <= 1'b0;
      dat_o   <= 8'h00;
      inta_o  <= 1'b0;
    end else begin
      sda_q  <= sda_i;
      ack_o  <= acc;
      inta_o <= ifl & ctr_ien;
      scl_o  <= scl_n;
      sda_o  <= sda_n;

      if (acc) dat_o <= rmux;

      // register writes
      if (acc && we_i) begin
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

      // IACK clears IF (before engine so completion wins)
      if (acc && we_i && (adr_i == 3'd4) && dat_i[0])
        ifl <= 1'b0;

      // bus busy tracking
      if (start_det)
        busy <= 1'b1;
      else if (stop_det)
        busy <= 1'b0;

      if (accept) begin
        c_sta <= dat_i[7];
        c_sto <= dat_i[6];
        c_rd  <= dat_i[5];
        c_wr  <= dat_i[4];
        c_ack <= dat_i[3];
        shreg <= txr;
        bc    <= 4'd0;
        q     <= 2'd0;
        tip   <= 1'b1;
        if (dat_i[7]) begin
          st <= S_START;
          al <= 1'b0;
        end else if (st == S_IDLE) begin
          st <= S_PRE;
        end else if (dat_i[5] | dat_i[4]) begin
          st <= S_BIT;
        end else begin
          st <= S_STOP;
        end
      end else if (stop_det && st != S_IDLE && st != S_STOP) begin
        // arbitration lost: STOP seen on the bus while not generating one
        al  <= 1'b1;
        ifl <= 1'b1;
        tip <= 1'b0;
        st  <= S_IDLE;
        q   <= 2'd0;
        bc  <= 4'd0;
      end else if (tick) begin
        case (st)
          S_PRE: begin
            q  <= 2'd0;
            st <= (c_wr | c_rd) ? S_BIT : S_STOP;
          end

          S_START: begin
            if (q != 2'd3) begin
              q <= q + 2'd1;
            end else begin
              q <= 2'd0;
              if (c_wr | c_rd) st <= S_BIT;
              else if (c_sto)  st <= S_STOP;
              else begin
                tip <= 1'b0;
                ifl <= 1'b1;
                st  <= S_HOLD;
              end
            end
          end

          S_BIT: begin
            if (q == 2'd2 && !c_rd && sda_o && !sda_i) begin
              // arbitration lost on a sent 1
              al  <= 1'b1;
              ifl <= 1'b1;
              tip <= 1'b0;
              st  <= S_IDLE;
              q   <= 2'd0;
              bc  <= 4'd0;
            end else begin
              if (q == 2'd2 && c_rd) rsh <= {rsh[6:0], sda_i};
              if (q != 2'd3) begin
                q <= q + 2'd1;
              end else begin
                q     <= 2'd0;
                shreg <= {shreg[6:0], 1'b0};
                if (bc == 4'd7) begin
                  bc <= 4'd0;
                  st <= S_ACK;
                end else begin
                  bc <= bc + 4'd1;
                end
              end
            end
          end

          S_ACK: begin
            if (q == 2'd2 && c_rd && sda_o && !sda_i) begin
              // arbitration lost on our not-acknowledge
              al  <= 1'b1;
              ifl <= 1'b1;
              tip <= 1'b0;
              st  <= S_IDLE;
              q   <= 2'd0;
            end else begin
              if (q == 2'd2 && !c_rd) rxack <= sda_i;
              if (q != 2'd3) begin
                q <= q + 2'd1;
              end else begin
                q <= 2'd0;
                if (c_rd) rxr <= rsh;
                if (c_sto) begin
                  st <= S_STOP;
                end else begin
                  tip <= 1'b0;
                  ifl <= 1'b1;
                  st  <= S_HOLD;
                end
              end
            end
          end

          S_STOP: begin
            if (q != 2'd3) begin
              q <= q + 2'd1;
            end else begin
              q   <= 2'd0;
              tip <= 1'b0;
              ifl <= 1'b1;
              st  <= S_IDLE;
            end
          end

          default: ;
        endcase
      end

      // phase timer: counts P = PRER+1 cycles, held while the slave stretches the clock
      if (accept || hold_s || tick)
        cnt <= 16'd0;
      else
        cnt <= cnt + 16'd1;
    end
  end

endmodule
