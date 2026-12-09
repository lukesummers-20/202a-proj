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

  typedef enum logic [1:0] {O_IDLE, O_START, O_BYTE, O_STOP} op_t;

  op_t         op;
  logic [1:0]  q;          // quarter-phase index within an operation
  logic [3:0]  bidx;       // bit index 0..7, 8 = ninth (ACK) pulse
  logic [15:0] prer;
  logic        en, ien;
  logic [7:0]  txr, rxr, rsh;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic        held;       // core holds the bus
  logic        tip, al, if_flag_q, busy, rxack;
  logic [15:0] cnt;        // quarter-phase timing counter
  logic        prev_sda;
  logic        active, adv, arb_chk, stop_chk, byte_sda;

  assign active = (op != O_IDLE);
  assign adv    = active && (cnt == prer) && (!scl_o || scl_i);

  // data bit / ack bit driven during a byte transfer
  always_comb begin
    if (bidx < 4'd8) byte_sda = c_wr ? txr[3'd7 - bidx[2:0]] : 1'b1;
    else             byte_sda = c_wr ? 1'b1 : c_ack;
  end

  // line outputs decoded from the current state
  always_comb begin
    scl_o = 1'b1;
    sda_o = 1'b1;
    case (op)
      O_IDLE: begin
        scl_o = ~held;
        sda_o = 1'b1;
      end
      O_START: begin
        case (q)
          2'd0:    begin scl_o = 1'b0; sda_o = 1'b1; end
          2'd1:    begin scl_o = 1'b1; sda_o = 1'b1; end
          2'd2:    begin scl_o = 1'b1; sda_o = 1'b0; end
          default: begin scl_o = 1'b0; sda_o = 1'b0; end
        endcase
      end
      O_BYTE: begin
        scl_o = (q == 2'd1) || (q == 2'd2);
        sda_o = byte_sda;
      end
      default: begin // O_STOP
        scl_o = (q != 2'd0);
        sda_o = (q == 2'd2);
      end
    endcase
  end

  always_comb begin
    inta_o = if_flag_q & ien;
  end

  // arbitration loss detection
  assign arb_chk  = active && (op == O_BYTE) && ((q == 2'd1) || (q == 2'd2)) &&
                    scl_i && sda_o && !sda_i &&
                    ((c_wr && (bidx < 4'd8)) || (c_rd && (bidx == 4'd8)));
  assign stop_chk = active && (op != O_STOP) && scl_i && sda_i && !prev_sda;

  always_ff @(posedge clk) begin
    if (rst) begin
      prer     <= 16'hFFFF;
      en       <= 1'b0;
      ien      <= 1'b0;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      rsh      <= 8'h00;
      c_sta    <= 1'b0;
      c_sto    <= 1'b0;
      c_rd     <= 1'b0;
      c_wr     <= 1'b0;
      c_ack    <= 1'b0;
      held     <= 1'b0;
      tip      <= 1'b0;
      al       <= 1'b0;
      if_flag_q      <= 1'b0;
      busy     <= 1'b0;
      rxack    <= 1'b0;
      op       <= O_IDLE;
      q        <= 2'd0;
      bidx     <= 4'd0;
      cnt      <= 16'd0;
      prev_sda <= 1'b1;
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
    end else begin
      ack_o    <= 1'b0;
      prev_sda <= sda_i;

      // bus-level START / STOP tracking
      if (scl_i && prev_sda && !sda_i)      busy <= 1'b1;
      else if (scl_i && !prev_sda && sda_i) busy <= 1'b0;

      // register bus access (takes effect exactly once)
      if (cyc_i && stb_i && !ack_o) begin
        ack_o <= 1'b1;
        dat_o <= 8'h00;
        case (adr_i)
          3'd0: begin
            if (we_i) prer[7:0] <= dat_i;
            dat_o <= prer[7:0];
          end
          3'd1: begin
            if (we_i) prer[15:8] <= dat_i;
            dat_o <= prer[15:8];
          end
          3'd2: begin
            if (we_i) begin
              en  <= dat_i[7];
              ien <= dat_i[6];
            end
            dat_o <= {en, ien, 6'b0};
          end
          3'd3: begin
            if (we_i) txr <= dat_i;
            dat_o <= rxr;
          end
          3'd4: begin
            dat_o <= {rxack, busy, al, 3'b000, tip, if_flag_q};
            if (we_i) begin
              if (dat_i[0]) if_flag_q <= 1'b0;   // IACK
              if (en && (op == O_IDLE) && (dat_i[6] || dat_i[5] || dat_i[4])) begin
                if (dat_i[7]) al <= 1'b0;
                c_sta <= dat_i[7];
                c_sto <= dat_i[6];
                c_rd  <= dat_i[5];
                c_wr  <= dat_i[4];
                c_ack <= dat_i[3];
                tip   <= dat_i[5] || dat_i[4];
                bidx  <= 4'd0;
                if (dat_i[7]) begin
                  op <= O_START;
                  q  <= held ? 2'd0 : 2'd1;
                end else if (dat_i[5] || dat_i[4]) begin
                  op <= O_BYTE;
                  q  <= 2'd0;
                end else begin
                  op <= O_STOP;
                  q  <= 2'd0;
                end
              end
            end
          end
          default: dat_o <= 8'h00;
        endcase
      end

      // command engine (assignments here override bus-side IACK clears)
      if (active) begin
        if (arb_chk || stop_chk) begin
          op   <= O_IDLE;
          held <= 1'b0;
          tip  <= 1'b0;
          al   <= 1'b1;
          if_flag_q  <= 1'b1;
        end else if (adv) begin
          case (op)
            O_START: begin
              if (q == 2'd3) begin
                held <= 1'b1;
                if (c_rd || c_wr) begin
                  op   <= O_BYTE;
                  q    <= 2'd0;
                  bidx <= 4'd0;
                end else if (c_sto) begin
                  op <= O_STOP;
                  q  <= 2'd0;
                end else begin
                  op  <= O_IDLE;
                  tip <= 1'b0;
                  if_flag_q <= 1'b1;
                end
              end else begin
                q <= q + 2'd1;
              end
            end

            O_BYTE: begin
              if (q == 2'd3) begin
                if (bidx == 4'd8) begin
                  if (c_rd) rxr <= rsh;
                  if (c_sto) begin
                    op <= O_STOP;
                    q  <= 2'd0;
                  end else begin
                    op   <= O_IDLE;
                    held <= 1'b1;
                    tip  <= 1'b0;
                    if_flag_q  <= 1'b1;
                  end
                end else begin
                  bidx <= bidx + 4'd1;
                  q    <= 2'd0;
                end
              end else begin
                q <= q + 2'd1;
              end
              if (q == 2'd2) begin
                if ((bidx < 4'd8) && c_rd) rsh <= {rsh[6:0], sda_i};
                if ((bidx == 4'd8) && c_wr) rxack <= sda_i;
              end
            end

            default: begin // O_STOP
              if (q == 2'd2) begin
                op   <= O_IDLE;
                held <= 1'b0;
                tip  <= 1'b0;
                if_flag_q  <= 1'b1;
              end else begin
                q <= q + 2'd1;
              end
            end
          endcase
        end
      end

      // clock-phase timing counter with clock-stretch handling
      if (!active || adv)            cnt <= 16'd0;
      else if (!scl_o || scl_i)      cnt <= cnt + 16'd1;
      else                           cnt <= 16'd0;
    end
  end

endmodule
