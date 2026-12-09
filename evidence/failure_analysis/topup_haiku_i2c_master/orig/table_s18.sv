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
    S_PRE   = 3'd1,
    S_START = 3'd2,
    S_WBIT  = 3'd3,
    S_RBIT  = 3'd4,
    S_WACK  = 3'd5,
    S_RACK  = 3'd6,
    S_STOP  = 3'd7
  } state_t;

  state_t      st;
  logic [1:0]  q;
  logic [15:0] cnt;
  logic [15:0] prer;
  logic        en;
  logic        ien;
  logic [7:0]  txr;
  logic [7:0]  rxr;
  logic [7:0]  shreg;
  logic [2:0]  bitcnt;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic        hold;
  logic        rxack;
  logic        busy;
  logic        al;
  logic        tip;
  logic        iflag;
  logic        sda_prev;
  logic        ack_q;
  logic [7:0]  dat_q;

  logic        scl_n;
  logic        sda_n;
  logic        acc;
  logic        stretch;
  logic        qtick;
  logic        al_stop;
  logic        al_data;
  logic        al_now;

  assign acc     = cyc_i & stb_i & ~ack_q;
  assign stretch = (st != S_IDLE) && scl_n && !scl_i;
  assign qtick   = (st != S_IDLE) && !stretch && (cnt == prer);

  assign al_stop = (st != S_IDLE) && (st != S_STOP) && scl_i && !sda_prev && sda_i;
  assign al_data = ((st == S_WBIT) || (st == S_RACK)) &&
                   ((q == 2'd1) || (q == 2'd2)) &&
                   scl_i && sda_n && !sda_i;
  assign al_now  = al_stop || al_data;

  // Line drive decoded from sequencer state and quarter index
  always_comb begin
    scl_n = 1'b1;
    sda_n = 1'b1;
    case (st)
      S_IDLE: begin
        scl_n = ~hold;
        sda_n = 1'b1;
      end
      S_PRE: begin
        scl_n = 1'b0;
        sda_n = 1'b1;
      end
      S_START: begin
        case (q)
          2'd0:    begin scl_n = ~hold; sda_n = 1'b1; end
          2'd1:    begin scl_n = 1'b1;  sda_n = 1'b1; end
          2'd2:    begin scl_n = 1'b1;  sda_n = 1'b0; end
          default: begin scl_n = 1'b0;  sda_n = 1'b0; end
        endcase
      end
      S_WBIT: begin
        scl_n = (q == 2'd1) || (q == 2'd2);
        sda_n = shreg[7];
      end
      S_RBIT, S_WACK: begin
        scl_n = (q == 2'd1) || (q == 2'd2);
        sda_n = 1'b1;
      end
      S_RACK: begin
        scl_n = (q == 2'd1) || (q == 2'd2);
        sda_n = ~c_ack;
      end
      S_STOP: begin
        case (q)
          2'd0:    begin scl_n = 1'b0; sda_n = 1'b0; end
          2'd1:    begin scl_n = 1'b1; sda_n = 1'b0; end
          2'd2:    begin scl_n = 1'b1; sda_n = 1'b0; end
          default: begin scl_n = 1'b1; sda_n = 1'b1; end
        endcase
      end
      default: begin
        scl_n = 1'b1;
        sda_n = 1'b1;
      end
    endcase
  end

  assign scl_o  = scl_n;
  assign sda_o  = sda_n;
  assign dat_o  = dat_q;
  assign ack_o  = ack_q;
  assign inta_o = iflag & ien;

  always_ff @(posedge clk) begin
    if (rst) begin
      prer     <= 16'hFFFF;
      en       <= 1'b0;
      ien      <= 1'b0;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      shreg    <= 8'h00;
      bitcnt   <= 3'd0;
      c_sta    <= 1'b0;
      c_sto    <= 1'b0;
      c_rd     <= 1'b0;
      c_wr     <= 1'b0;
      c_ack    <= 1'b0;
      hold     <= 1'b0;
      rxack    <= 1'b0;
      busy     <= 1'b0;
      al       <= 1'b0;
      tip      <= 1'b0;
      iflag    <= 1'b0;
      sda_prev <= 1'b1;
      ack_q    <= 1'b0;
      dat_q    <= 8'h00;
      st       <= S_IDLE;
      q        <= 2'd0;
      cnt      <= 16'd0;
    end else begin
      ack_q    <= acc;
      sda_prev <= sda_i;

      // ---------------- register bus access ----------------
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
              if (dat_i[7]) al <= 1'b0;
              if (dat_i[0]) iflag <= 1'b0;
              if (en && (dat_i[6] || dat_i[5] || dat_i[4])) begin
                c_sta <= dat_i[7];
                c_sto <= dat_i[6];
                c_rd  <= dat_i[5];
                c_wr  <= dat_i[4];
                c_ack <= dat_i[3];
                tip   <= 1'b1;
                q     <= 2'd0;
                cnt   <= 16'd0;
                bitcnt <= 3'd0;
                shreg <= txr;
                if (dat_i[7])       st <= S_START;
                else if (!hold)     st <= S_PRE;
                else if (dat_i[4])  st <= S_WBIT;
                else if (dat_i[5])  st <= S_RBIT;
                else                st <= S_STOP;
              end
            end
            default: ;
          endcase
        end else begin
          case (adr_i)
            3'd0: dat_q <= prer[7:0];
            3'd1: dat_q <= prer[15:8];
            3'd2: dat_q <= {en, ien, 6'b0};
            3'd3: dat_q <= rxr;
            3'd4: dat_q <= {rxack, busy, al, 3'b000, tip, iflag};
            default: dat_q <= 8'h00;
          endcase
        end
      end

      // ---------------- command sequencer ----------------
      if (st == S_IDLE) begin
        cnt <= 16'd0;
      end else begin
        if (stretch)
          cnt <= 16'd0;
        else if (cnt == prer)
          cnt <= 16'd0;
        else
          cnt <= cnt + 16'd1;

        if (qtick) begin
          q <= q + 2'd1;

          // sampling in the high phase (quarter 2)
          if (q == 2'd2) begin
            if (st == S_RBIT) shreg <= {shreg[6:0], sda_i};
            if (st == S_WACK) rxack <= sda_i;
          end

          if (q == 2'd3) begin
            case (st)
              S_PRE, S_START: begin
                if (st == S_START) hold <= 1'b1;
                if (c_wr) begin
                  st     <= S_WBIT;
                  bitcnt <= 3'd0;
                end else if (c_rd) begin
                  st     <= S_RBIT;
                  bitcnt <= 3'd0;
                end else if (c_sto) begin
                  st <= S_STOP;
                end else begin
                  st    <= S_IDLE;
                  tip   <= 1'b0;
                  iflag <= 1'b1;
                  hold  <= 1'b1;
                end
              end
              S_WBIT: begin
                shreg <= {shreg[6:0], 1'b0};
                if (bitcnt == 3'd7) begin
                  st     <= S_WACK;
                  bitcnt <= 3'd0;
                end else begin
                  bitcnt <= bitcnt + 3'd1;
                end
              end
              S_RBIT: begin
                if (bitcnt == 3'd7) begin
                  st     <= S_RACK;
                  bitcnt <= 3'd0;
                end else begin
                  bitcnt <= bitcnt + 3'd1;
                end
              end
              S_WACK: begin
                if (c_sto) begin
                  st <= S_STOP;
                end else begin
                  st    <= S_IDLE;
                  tip   <= 1'b0;
                  iflag <= 1'b1;
                  hold  <= 1'b1;
                end
              end
              S_RACK: begin
                rxr <= shreg;
                if (c_sto) begin
                  st <= S_STOP;
                end else begin
                  st    <= S_IDLE;
                  tip   <= 1'b0;
                  iflag <= 1'b1;
                  hold  <= 1'b1;
                end
              end
              S_STOP: begin
                st    <= S_IDLE;
                hold  <= 1'b0;
                tip   <= 1'b0;
                iflag <= 1'b1;
              end
              default: st <= S_IDLE;
            endcase
          end
        end
      end

      // ---------------- arbitration lost (highest priority) ----------------
      if (al_now && (st != S_IDLE)) begin
        st    <= S_IDLE;
        hold  <= 1'b0;
        al    <= 1'b1;
        iflag <= 1'b1;
        tip   <= 1'b0;
      end

      // ---------------- bus START / STOP tracking ----------------
      if (scl_i && sda_prev && !sda_i)
        busy <= 1'b1;
      else if (scl_i && !sda_prev && sda_i)
        busy <= 1'b0;
    end
  end

endmodule
