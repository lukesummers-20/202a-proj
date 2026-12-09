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

  typedef enum logic [1:0] {S_IDLE, S_START, S_BIT, S_STOP} state_t;

  state_t      st;
  logic [1:0]  q;          // quarter-phase index within a state
  logic [3:0]  bitn;       // 0..7 data bits, 8 = acknowledge bit
  logic [15:0] cnt;        // quarter-phase timer
  logic [15:0] prer;
  logic        ctr_en, ctr_ien;
  logic [7:0]  txr, rxr;
  logic        cmd_sto, cmd_rd, cmd_wr, cmd_ack;
  logic        tip, al, iflag, busy, rxack;
  logic        scl_r, sda_r, sda_prev;
  logic        scl_c, sda_c;
  logic        active, hold, start_det, stop_det, data_loss, tick;
  logic        accept;
  logic [7:0]  rdata;

  // Bus access acceptance: first edge seeing the access, ack for one cycle
  always_comb begin
    accept = cyc_i && stb_i && !ack_o;
  end

  // Read data multiplexer
  always_comb begin
    case (adr_i)
      3'd0:    rdata = prer[7:0];
      3'd1:    rdata = prer[15:8];
      3'd2:    rdata = {ctr_en, ctr_ien, 6'b000000};
      3'd3:    rdata = rxr;
      3'd4:    rdata = {rxack, busy, al, 3'b000, tip, iflag};
      default: rdata = 8'h00;
    endcase
  end

  // Bus-level outputs of the bit engine (combinational from state)
  always_comb begin
    scl_c = scl_r;
    sda_c = sda_r;
    case (st)
      S_START: begin
        case (q)
          2'd0:    begin scl_c = 1'b0; sda_c = 1'b1; end
          2'd1:    begin scl_c = 1'b1; sda_c = 1'b1; end
          2'd2:    begin scl_c = 1'b1; sda_c = 1'b0; end
          default: begin scl_c = 1'b0; sda_c = 1'b0; end
        endcase
      end
      S_BIT: begin
        scl_c = q[1];
        if (bitn[3])
          sda_c = cmd_wr ? 1'b1 : cmd_ack;               // acknowledge bit
        else
          sda_c = cmd_wr ? txr[~bitn[2:0]] : 1'b1;       // data bit
      end
      S_STOP: begin
        case (q)
          2'd0:    begin scl_c = 1'b0; sda_c = 1'b0; end
          2'd1:    begin scl_c = 1'b1; sda_c = 1'b0; end
          default: begin scl_c = 1'b1; sda_c = 1'b1; end
        endcase
      end
      default: begin
        scl_c = scl_r;
        sda_c = sda_r;
      end
    endcase
  end

  // Engine helper signals
  always_comb begin
    active     = (st != S_IDLE);
    hold       = active && scl_c && !scl_i;                  // clock stretched by slave
    tick       = active && !hold && (cnt == 16'd0);
    start_det  = scl_i && sda_prev && !sda_i;
    stop_det   = scl_i && !sda_prev && sda_i;
    data_loss  = (st == S_BIT) && (q == 2'd3) && sda_c && !sda_i &&
                 (bitn[3] ? cmd_rd : cmd_wr);
    inta_o     = iflag & ctr_ien;
  end

  assign scl_o = scl_c;
  assign sda_o = sda_c;

  always_ff @(posedge clk) begin
    if (rst) begin
      prer     <= 16'hFFFF;
      ctr_en   <= 1'b0;
      ctr_ien  <= 1'b0;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      cmd_sto  <= 1'b0;
      cmd_rd   <= 1'b0;
      cmd_wr   <= 1'b0;
      cmd_ack  <= 1'b0;
      tip      <= 1'b0;
      al       <= 1'b0;
      iflag    <= 1'b0;
      busy     <= 1'b0;
      rxack    <= 1'b0;
      scl_r    <= 1'b1;
      sda_r    <= 1'b1;
      sda_prev <= 1'b1;
      st       <= S_IDLE;
      q        <= 2'd0;
      bitn     <= 4'd0;
      cnt      <= 16'd0;
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
    end else begin
      sda_prev <= sda_i;
      scl_r    <= scl_c;
      sda_r    <= sda_c;
      ack_o    <= accept;

      // Bus-busy tracking (any device)
      if (start_det)
        busy <= 1'b1;
      else if (stop_det)
        busy <= 1'b0;

      // Register access
      if (accept) begin
        dat_o <= rdata;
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
              if (dat_i[0])
                iflag <= 1'b0;
              if (ctr_en && (st == S_IDLE) && (dat_i[6] || dat_i[5] || dat_i[4])) begin
                cmd_sto <= dat_i[6];
                cmd_rd  <= dat_i[5];
                cmd_wr  <= dat_i[4];
                cmd_ack <= dat_i[3];
                tip     <= 1'b1;
                if (dat_i[7])
                  al <= 1'b0;
                q    <= 2'd0;
                bitn <= 4'd0;
                cnt  <= prer;
                if (dat_i[7])
                  begin st <= S_START; q <= scl_r ? 2'd1 : 2'd0; end
                else if (dat_i[5] || dat_i[4])
                  st <= S_BIT;
                else
                  st <= S_STOP;
              end
            end
            default: ;
          endcase
        end
      end

      // Bit engine
      if (active) begin
        if ((stop_det && (st != S_STOP)) || (tick && data_loss)) begin
          // Arbitration lost: release both lines, abandon command
          st    <= S_IDLE;
          tip   <= 1'b0;
          al    <= 1'b1;
          iflag <= 1'b1;
          scl_r <= 1'b1;
          sda_r <= 1'b1;
        end else if (hold) begin
          // slave stretching the clock: wait
        end else if (cnt != 16'd0) begin
          cnt <= cnt - 16'd1;
        end else begin
          cnt <= prer;
          case (st)
            S_START: begin
              if (q != 2'd3) begin
                q <= q + 2'd1;
              end else begin
                q <= 2'd0;
                if (cmd_rd || cmd_wr) begin
                  st   <= S_BIT;
                  bitn <= 4'd0;
                end else if (cmd_sto) begin
                  st <= S_STOP;
                end else begin
                  st    <= S_IDLE;
                  tip   <= 1'b0;
                  iflag <= 1'b1;
                  scl_r <= 1'b0;
                end
              end
            end

            S_BIT: begin
              if (q != 2'd3) begin
                q <= q + 2'd1;
              end else begin
                q <= 2'd0;
                if (!bitn[3]) begin
                  if (cmd_rd)
                    rxr <= {rxr[6:0], sda_i};
                  bitn <= bitn + 4'd1;
                end else begin
                  if (cmd_wr)
                    rxack <= sda_i;
                  if (cmd_sto) begin
                    st <= S_STOP;
                  end else begin
                    st    <= S_IDLE;
                    tip   <= 1'b0;
                    iflag <= 1'b1;
                    scl_r <= 1'b0;
                  end
                end
              end
            end

            S_STOP: begin
              if (q != 2'd2) begin
                q <= q + 2'd1;
              end else begin
                q     <= 2'd0;
                st    <= S_IDLE;
                tip   <= 1'b0;
                iflag <= 1'b1;
              end
            end

            default: st <= S_IDLE;
          endcase
        end
      end
    end
  end

endmodule
