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
    S_IDLE = 4'd0,   // bus released, waiting for command
    S_REP  = 4'd1,   // repeated START: sda released, scl low
    S_H1   = 4'd2,   // scl released, sda released
    S_STA  = 4'd3,   // START: sda pulled low while scl high
    S_STAL = 4'd4,   // scl pulled low after START
    S_BYTE = 4'd5,   // byte transfer (q = quarter step, bc = bit count)
    S_STOL = 4'd6,   // STOP: scl low, sda low
    S_STOH = 4'd7,   // STOP: scl high, sda low
    S_STOP = 4'd8,   // STOP: scl high, sda released
    S_HOLD = 4'd9    // command done without STO, scl held low
  } state_t;

  state_t      st;
  logic [15:0] prer;
  logic        en;
  logic        ien;
  logic [7:0]  txr;
  logic [7:0]  rxr;
  logic        cmd_sta, cmd_sto, cmd_rd, cmd_wr, cmd_ack;
  logic        al, busy, tip, iflg, rxack;
  logic [15:0] cnt;
  logic [1:0]  q;
  logic [3:0]  bc;
  logic        prev_scl, prev_sda;

  logic        acc;
  logic        cmd_go;
  logic        scl_w, sda_w;
  logic        tick;
  logic        start_det, stop_det;
  logic        lost;

  always_comb begin
    acc = cyc_i & stb_i & ~ack_o;
  end

  always_comb begin
    start_det = scl_i & prev_scl & ~sda_i & prev_sda;
    stop_det  = scl_i & prev_scl & sda_i & ~prev_sda;
  end

  always_comb begin
    cmd_go = acc & we_i & (adr_i == 3'd4) & en &
             (dat_i[6] | dat_i[5] | dat_i[4]) &
             ((st == S_IDLE) | (st == S_HOLD));
  end

  // Line levels driven by the state
  always_comb begin
    case (st)
      S_IDLE: begin scl_w = 1'b1; sda_w = 1'b1; end
      S_REP:  begin scl_w = 1'b0; sda_w = 1'b1; end
      S_H1:   begin scl_w = 1'b1; sda_w = 1'b1; end
      S_STA:  begin scl_w = 1'b1; sda_w = 1'b0; end
      S_STAL: begin scl_w = 1'b0; sda_w = 1'b0; end
      S_BYTE: begin
        scl_w = q[1];
        if (bc == 4'd8)
          sda_w = cmd_rd ? cmd_ack : 1'b1;
        else if (cmd_wr)
          sda_w = txr[3'd7 - bc[2:0]];
        else
          sda_w = 1'b1;
      end
      S_STOL: begin scl_w = 1'b0; sda_w = 1'b0; end
      S_STOH: begin scl_w = 1'b1; sda_w = 1'b0; end
      S_STOP: begin scl_w = 1'b1; sda_w = 1'b1; end
      S_HOLD: begin scl_w = 1'b0; sda_w = cmd_rd ? cmd_ack : 1'b1; end
      default: begin scl_w = 1'b1; sda_w = 1'b1; end
    endcase
  end

  always_comb begin
    scl_o = scl_w;
    sda_o = sda_w;
  end

  // End of current quarter step (stretch-aware for released clock)
  always_comb begin
    if (scl_w)
      tick = (cnt == prer) && scl_i;
    else
      tick = (cnt == prer);
  end

  // Arbitration loss detection
  always_comb begin
    lost = 1'b0;
    case (st)
      S_REP, S_H1, S_STA, S_STAL:
        lost = stop_det;
      S_BYTE:
        lost = stop_det |
               (scl_i & q[1] & cmd_wr & (bc != 4'd8) &
                txr[3'd7 - bc[2:0]] & ~sda_i);
      default:
        lost = 1'b0;
    endcase
  end

  always_comb begin
    inta_o = iflg & ien;
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      st       <= S_IDLE;
      prer     <= 16'hFFFF;
      en       <= 1'b0;
      ien      <= 1'b0;
      txr      <= 8'd0;
      rxr      <= 8'd0;
      cmd_sta  <= 1'b0;
      cmd_sto  <= 1'b0;
      cmd_rd   <= 1'b0;
      cmd_wr   <= 1'b0;
      cmd_ack  <= 1'b0;
      al       <= 1'b0;
      busy     <= 1'b0;
      tip      <= 1'b0;
      iflg     <= 1'b0;
      rxack    <= 1'b0;
      cnt      <= 16'd0;
      q        <= 2'd0;
      bc       <= 4'd0;
      prev_scl <= 1'b1;
      prev_sda <= 1'b1;
      ack_o    <= 1'b0;
      dat_o    <= 8'd0;
    end else begin
      prev_scl <= scl_i;
      prev_sda <= sda_i;
      ack_o    <= acc;

      // Bus-level busy tracking
      if (start_det)
        busy <= 1'b1;
      else if (stop_det)
        busy <= 1'b0;

      // Step counter
      if (tick || cmd_go || lost || (scl_w && !scl_i))
        cnt <= 16'd0;
      else
        cnt <= cnt + 16'd1;

      // Bus register access
      if (acc) begin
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
              if (dat_i[0]) iflg <= 1'b0;   // IACK
            end
            default: ;
          endcase
        end else begin
          case (adr_i)
            3'd0: dat_o <= prer[7:0];
            3'd1: dat_o <= prer[15:8];
            3'd2: dat_o <= {en, ien, 6'd0};
            3'd3: dat_o <= rxr;
            3'd4: dat_o <= {rxack, busy, al, 3'd0, tip, iflg};
            default: dat_o <= 8'd0;
          endcase
        end
      end

      // Command start
      if (cmd_go) begin
        cmd_sta <= dat_i[7];
        cmd_sto <= dat_i[6];
        cmd_rd  <= dat_i[5];
        cmd_wr  <= dat_i[4];
        cmd_ack <= dat_i[3];
        if (dat_i[7]) al <= 1'b0;
        tip <= dat_i[5] | dat_i[4];
        q   <= 2'd0;
        bc  <= 4'd0;
        if (dat_i[7])
          st <= (st == S_HOLD) ? S_REP : S_H1;
        else if (dat_i[5] | dat_i[4])
          st <= S_BYTE;
        else
          st <= S_STOL;
      end else if (lost) begin
        // Arbitration lost: abandon command, release lines
        st   <= S_IDLE;
        al   <= 1'b1;
        iflg <= 1'b1;
        tip  <= 1'b0;
      end else begin
        case (st)
          S_REP: if (tick) st <= S_H1;

          S_H1: if (tick) st <= S_STA;

          S_STA: if (tick) st <= S_STAL;

          S_STAL: if (tick) begin
            if (cmd_wr | cmd_rd) begin
              st <= S_BYTE;
              q  <= 2'd0;
              bc <= 4'd0;
            end else if (cmd_sto) begin
              st <= S_STOL;
            end else begin
              st   <= S_HOLD;
              iflg <= 1'b1;
              tip  <= 1'b0;
            end
          end

          S_BYTE: if (tick) begin
            if (q == 2'd3) begin
              q <= 2'd0;
              if (bc == 4'd8) begin
                if (cmd_wr) rxack <= sda_i;
                if (cmd_sto) begin
                  st <= S_STOL;
                end else begin
                  st   <= S_HOLD;
                  iflg <= 1'b1;
                  tip  <= 1'b0;
                end
              end else begin
                bc <= bc + 4'd1;
                if (cmd_rd) rxr <= {rxr[6:0], sda_i};
              end
            end else begin
              q <= q + 2'd1;
            end
          end

          S_STOL: if (tick) st <= S_STOH;

          S_STOH: if (tick) st <= S_STOP;

          S_STOP: if (tick) begin
            st   <= S_IDLE;
            iflg <= 1'b1;
            tip  <= 1'b0;
          end

          default: ;
        endcase
      end
    end
  end

endmodule
