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
    S_IDLE  = 3'd0,
    S_START = 3'd1,
    S_WBIT  = 3'd2,
    S_RBIT  = 3'd3,
    S_WACK  = 3'd4,
    S_RACK  = 3'd5,
    S_STOP  = 3'd6
  } state_t;

  state_t      st;
  logic [1:0]  q;          // quarter-phase within a bit/condition operation
  logic [2:0]  bitcnt;
  logic [15:0] cnt;        // quarter-phase timing counter
  logic [15:0] prer;
  logic        ctr_en, ctr_ien;
  logic [7:0]  txr, rxr, wsh;
  logic        rxack, busy, al, tip, iflag;
  logic        c_sto, c_rd, c_wr, ackv;
  logic        bus_held;
  logic        prev_scl, prev_sda;
  logic        acc;
  logic        scl_n, sda_n;
  logic        can_count;
  logic        start_det, stop_det;
  logic        al_hit;
  logic [7:0]  rd_val;

  assign acc      = cyc_i && stb_i && !ack_o;
  assign start_det = prev_scl && scl_i && prev_sda && !sda_i;
  assign stop_det  = prev_scl && scl_i && !prev_sda && sda_i;
  assign inta_o    = iflag && ctr_ien;

  // Line outputs decoded from engine state
  always_comb begin
    scl_n = 1'b1;
    sda_n = 1'b1;
    case (st)
      S_IDLE: begin
        scl_n = ~bus_held;
        sda_n = 1'b1;
      end
      S_START: begin
        case (q)
          2'd0:    begin scl_n = ~bus_held; sda_n = 1'b1; end
          2'd1:    begin scl_n = 1'b1;      sda_n = 1'b1; end
          2'd2:    begin scl_n = 1'b1;      sda_n = 1'b0; end
          default: begin scl_n = 1'b0;      sda_n = 1'b0; end
        endcase
      end
      S_WBIT: begin
        scl_n = (q == 2'd0 || q == 2'd3) ? 1'b0 : 1'b1;
        sda_n = wsh[7];
      end
      S_RBIT, S_WACK: begin
        scl_n = (q == 2'd0 || q == 2'd3) ? 1'b0 : 1'b1;
        sda_n = 1'b1;
      end
      S_RACK: begin
        scl_n = (q == 2'd0 || q == 2'd3) ? 1'b0 : 1'b1;
        sda_n = ackv;
      end
      S_STOP: begin
        case (q)
          2'd0:    begin scl_n = 1'b0; sda_n = 1'b0; end
          2'd3:    begin scl_n = 1'b1; sda_n = 1'b1; end
          default: begin scl_n = 1'b1; sda_n = 1'b0; end
        endcase
      end
      default: begin
        scl_n = 1'b1;
        sda_n = 1'b1;
      end
    endcase
  end

  assign scl_o = scl_n;
  assign sda_o = sda_n;

  // Clock stretching: counting only when the core's clock is low or the bus clock is high
  assign can_count = ~scl_n | scl_i;

  // Arbitration loss detection
  always_comb begin
    al_hit = 1'b0;
    if (st != S_IDLE && st != S_STOP && stop_det)
      al_hit = 1'b1;
    if (st == S_WBIT && q == 2'd2 && cnt == 16'd0 && can_count && wsh[7] && !sda_i)
      al_hit = 1'b1;
    if (st == S_RACK && q == 2'd2 && cnt == 16'd0 && can_count && ackv && !sda_i)
      al_hit = 1'b1;
  end

  // Read data mux
  always_comb begin
    case (adr_i)
      3'd0:    rd_val = prer[7:0];
      3'd1:    rd_val = prer[15:8];
      3'd2:    rd_val = {ctr_en, ctr_ien, 6'b0};
      3'd3:    rd_val = rxr;
      3'd4:    rd_val = {rxack, busy, al, 3'b0, tip, iflag};
      default: rd_val = 8'h00;
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      st       <= S_IDLE;
      q        <= 2'd0;
      bitcnt   <= 3'd0;
      cnt      <= 16'd0;
      prer     <= 16'hFFFF;
      ctr_en   <= 1'b0;
      ctr_ien  <= 1'b0;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      wsh      <= 8'h00;
      rxack    <= 1'b0;
      busy     <= 1'b0;
      al       <= 1'b0;
      tip      <= 1'b0;
      iflag    <= 1'b0;
      c_sto    <= 1'b0;
      c_rd     <= 1'b0;
      c_wr     <= 1'b0;
      ackv     <= 1'b0;
      bus_held <= 1'b0;
      prev_scl <= 1'b1;
      prev_sda <= 1'b1;
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
    end else begin
      ack_o    <= acc;
      prev_scl <= scl_i;
      prev_sda <= sda_i;

      // Register bus access
      if (acc) begin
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
            3'd4: begin
              if (dat_i[0]) iflag <= 1'b0;
            end
            default: ;
          endcase
        end
      end

      // Bus busy tracking
      if (stop_det)
        busy <= 1'b0;
      else if (start_det)
        busy <= 1'b1;

      // Bit engine / command sequencing
      if (st != S_IDLE) begin
        if (al_hit) begin
          st       <= S_IDLE;
          bus_held <= 1'b0;
          al       <= 1'b1;
          tip      <= 1'b0;
          iflag    <= 1'b1;
        end else if (!can_count) begin
          cnt <= prer;
        end else if (cnt != 16'd0) begin
          cnt <= cnt - 16'd1;
        end else begin
          cnt <= prer;
          if (q != 2'd3) begin
            q <= q + 2'd1;
            if (q == 2'd2) begin
              if (st == S_RBIT) rxr   <= {rxr[6:0], sda_i};
              if (st == S_WACK) rxack <= sda_i;
            end
          end else begin
            q <= 2'd0;
            case (st)
              S_START: begin
                bus_held <= 1'b1;
                bitcnt   <= 3'd7;
                if (c_wr)       st <= S_WBIT;
                else if (c_rd)  st <= S_RBIT;
                else if (c_sto) st <= S_STOP;
                else begin
                  st    <= S_IDLE;
                  iflag <= 1'b1;
                  tip   <= 1'b0;
                end
              end
              S_WBIT: begin
                wsh <= {wsh[6:0], 1'b0};
                if (bitcnt == 3'd0) st <= S_WACK;
                else bitcnt <= bitcnt - 3'd1;
              end
              S_RBIT: begin
                if (bitcnt == 3'd0) st <= S_RACK;
                else bitcnt <= bitcnt - 3'd1;
              end
              S_WACK, S_RACK: begin
                if (c_sto) st <= S_STOP;
                else begin
                  st    <= S_IDLE;
                  iflag <= 1'b1;
                  tip   <= 1'b0;
                end
              end
              S_STOP: begin
                bus_held <= 1'b0;
                st       <= S_IDLE;
                iflag    <= 1'b1;
                tip      <= 1'b0;
              end
              default: st <= S_IDLE;
            endcase
          end
        end
      end else if (acc && we_i && adr_i == 3'd4 && ctr_en &&
                   (dat_i[7] | dat_i[6] | dat_i[5] | dat_i[4])) begin
        // Command accepted
        c_sto  <= dat_i[6];
        c_rd   <= dat_i[5];
        c_wr   <= dat_i[4];
        ackv   <= dat_i[3];
        if (dat_i[7]) al <= 1'b0;
        if (dat_i[5] | dat_i[4]) tip <= 1'b1;
        wsh    <= txr;
        bitcnt <= 3'd7;
        q      <= 2'd0;
        cnt    <= prer;
        if (dat_i[7])      st <= S_START;
        else if (dat_i[4]) st <= S_WBIT;
        else if (dat_i[5]) st <= S_RBIT;
        else               st <= S_STOP;
      end
    end
  end

endmodule
