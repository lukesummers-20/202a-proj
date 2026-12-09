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

  typedef enum logic [2:0] {S_IDLE, S_START, S_BIT, S_STOP, S_WAIT} state_t;

  state_t      st;
  logic [1:0]  q;          // quarter index within an operation (each P clocks)
  logic [15:0] cnt;        // clock counter within a quarter
  logic [3:0]  bitn;       // bit index 0..7 data, 8 = ack
  logic [7:0]  sh;         // shift register (TX out / RX in)
  logic [7:0]  txr, rxr, ctr;
  logic [15:0] prer;
  logic        c_sta, c_sto, c_rd, c_wr, c_ackb;
  logic        cmd_active, bus_held;
  logic        sr_rxack, sr_busy, sr_al, sr_tip, sr_if;
  logic        prev_scl, prev_sda, rbit, sda_hold;
  logic        scl_c, sda_c;
  logic        start_det, stop_det, run, adv, lastc, drive_one;
  logic        al_stop, al_samp, op_end, cmd_end, acc;
  logic [7:0]  rd_val;

  assign acc       = cyc_i & stb_i & ~ack_o;
  assign start_det = scl_i & prev_scl & prev_sda & ~sda_i;
  assign stop_det  = scl_i & prev_scl & ~prev_sda & sda_i;
  assign run       = (st == S_START) || (st == S_BIT) || (st == S_STOP);
  assign adv       = run & (~scl_c | scl_i);   // stretch: count high phase only when bus is high
  assign lastc     = (cnt == prer);
  assign op_end    = adv & lastc & (q == 2'd3) & run;
  assign drive_one = (bitn != 4'd8) ? (c_wr & sh[7]) : (c_rd & c_ackb);
  assign al_stop   = cmd_active & stop_det & (st != S_STOP);
  assign al_samp   = adv & (st == S_BIT) & (q == 2'd2) & lastc & drive_one & ~sda_i;
  assign cmd_end   = op_end & (
                       (st == S_STOP) |
                       ((st == S_BIT) & (bitn == 4'd8) & ~c_sto) |
                       ((st == S_START) & ~c_wr & ~c_rd & ~c_sto));

  assign inta_o = sr_if & ctr[6];

  // Read data multiplexer
  always_comb begin
    case (adr_i)
      3'd0:    rd_val = prer[7:0];
      3'd1:    rd_val = prer[15:8];
      3'd2:    rd_val = ctr;
      3'd3:    rd_val = rxr;
      3'd4:    rd_val = {sr_rxack, sr_busy, sr_al, 3'b000, sr_tip, sr_if};
      default: rd_val = 8'h00;
    endcase
  end

  // Line drive (combinational from state, registered hold for WAIT)
  always_comb begin
    case (st)
      S_IDLE:  scl_c = 1'b1;
      S_START: scl_c = (q == 2'd0) ? ~bus_held : (q != 2'd3);
      S_BIT:   scl_c = (q == 2'd1) || (q == 2'd2);
      S_STOP:  scl_c = (q != 2'd0);
      default: scl_c = 1'b0;
    endcase
  end

  always_comb begin
    case (st)
      S_IDLE:  sda_c = 1'b1;
      S_START: sda_c = (q >= 2'd2) ? 1'b0 : 1'b1;
      S_BIT: begin
        if (bitn == 4'd8) sda_c = c_wr ? 1'b1 : c_ackb;
        else              sda_c = c_wr ? sh[7] : 1'b1;
      end
      S_STOP:  sda_c = (q >= 2'd2);
      default: sda_c = sda_hold;
    endcase
  end

  assign scl_o = scl_c;
  assign sda_o = sda_c;

  always_ff @(posedge clk) begin
    if (rst) begin
      prer        <= 16'hFFFF;
      ctr         <= 8'h00;
      txr         <= 8'h00;
      rxr         <= 8'h00;
      ack_o       <= 1'b0;
      dat_o       <= 8'h00;
      st          <= S_IDLE;
      q           <= 2'd0;
      cnt         <= 16'd0;
      bitn        <= 4'd0;
      sh          <= 8'h00;
      c_sta       <= 1'b0;
      c_sto       <= 1'b0;
      c_rd        <= 1'b0;
      c_wr        <= 1'b0;
      c_ackb      <= 1'b0;
      cmd_active  <= 1'b0;
      bus_held    <= 1'b0;
      sr_rxack    <= 1'b0;
      sr_busy     <= 1'b0;
      sr_al       <= 1'b0;
      sr_tip      <= 1'b0;
      sr_if       <= 1'b0;
      prev_scl    <= 1'b1;
      prev_sda    <= 1'b1;
      rbit        <= 1'b0;
      sda_hold    <= 1'b1;
    end else begin
      ack_o    <= acc;
      prev_scl <= scl_i;
      prev_sda <= sda_i;
      sda_hold <= sda_c;

      // Bus busy tracking
      if (start_det)      sr_busy <= 1'b1;
      else if (stop_det)  sr_busy <= 1'b0;

      // Register bus access
      if (acc) begin
        dat_o <= rd_val;
        case (adr_i)
          3'd0: if (we_i) prer[7:0]  <= dat_i;
          3'd1: if (we_i) prer[15:8] <= dat_i;
          3'd2: if (we_i) ctr        <= {dat_i[7:6], 6'b000000};
          3'd3: if (we_i) txr        <= dat_i;
          3'd4: if (we_i) begin
            if (dat_i[0]) sr_if <= 1'b0;
            if (ctr[7] && (dat_i[6] | dat_i[5] | dat_i[4])) begin
              c_sta      <= dat_i[7];
              c_sto      <= dat_i[6];
              c_rd       <= dat_i[5];
              c_wr       <= dat_i[4];
              c_ackb     <= dat_i[3];
              cmd_active <= 1'b1;
              if (dat_i[7]) sr_al <= 1'b0;
              sr_tip     <= dat_i[5] | dat_i[4];
              sh         <= txr;
              bitn       <= 4'd0;
              st         <= dat_i[7] ? S_START : ((dat_i[5] | dat_i[4]) ? S_BIT : S_STOP);
            end
          end
          default: ;
        endcase
      end

      // Arbitration lost
      if (al_stop || al_samp) begin
        st         <= S_IDLE;
        q          <= 2'd0;
        cnt        <= 16'd0;
        bus_held   <= 1'b0;
        cmd_active <= 1'b0;
        sr_al      <= 1'b1;
        sr_if      <= 1'b1;
        sr_tip     <= 1'b0;
      end else if (run && adv) begin
        if (!lastc) begin
          cnt <= cnt + 16'd1;
        end else begin
          cnt <= 16'd0;
          q   <= q + 2'd1;
          // sample point: end of quarter 2 (clock high)
          if (q == 2'd2) begin
            rbit <= sda_i;
            if (st == S_BIT && bitn == 4'd8 && c_wr)
              sr_rxack <= sda_i;
            if (st == S_BIT && bitn == 4'd7 && !c_wr)
              rxr <= {sh[6:0], sda_i};
          end
          // end of quarter 3: operation step
          if (q == 2'd3) begin
            case (st)
              S_START: begin
                bus_held <= 1'b1;
                if (c_wr | c_rd) begin
                  st   <= S_BIT;
                  bitn <= 4'd0;
                end else if (c_sto) begin
                  st <= S_STOP;
                end else begin
                  st <= S_WAIT;
                end
              end
              S_BIT: begin
                if (bitn != 4'd8) begin
                  bitn <= bitn + 4'd1;
                  sh   <= c_wr ? {sh[6:0], 1'b0} : {sh[6:0], rbit};
                end else if (c_sto) begin
                  st <= S_STOP;
                end else begin
                  st <= S_WAIT;
                end
              end
              S_STOP: begin
                st       <= S_IDLE;
                bus_held <= 1'b0;
              end
              default: ;
            endcase
          end
        end
      end

      // Command completion
      if (cmd_end) begin
        sr_if      <= 1'b1;
        sr_tip     <= 1'b0;
        cmd_active <= 1'b0;
      end
    end
  end

endmodule
