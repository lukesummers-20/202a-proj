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
    S_IDLE, S_STA_A, S_STA_B, S_STA_C, S_STA_D,
    S_STO_A, S_STO_B, S_STO_C, S_LO, S_HI
  } st_t;

  st_t        st;
  logic [15:0] prer;
  logic       en, ien;
  logic [7:0] txr, rxr, sh, rmux;
  logic       rxack, busy, al, tip, ifl, held;
  logic [3:0] bitn;
  logic [16:0] cnt, tgt;
  logic       c_sta, c_sto, c_rd, c_wr, c_ack;
  logic       psda, pscl;
  logic       acc, drive, scl_c, sda_c, bit_st, stop_own, start_raw, stop_raw, arb_lost;

  assign acc      = cyc_i & stb_i & ~ack_o;
  assign inta_o   = ifl & ien;
  assign scl_o    = scl_c;
  assign sda_o    = sda_c;
  assign bit_st   = (st == S_LO) | (st == S_HI);
  assign tgt      = bit_st ? {prer, 1'b1} : {1'b0, prer};
  assign start_raw = scl_i & pscl & psda & ~sda_i;
  assign stop_raw  = scl_i & pscl & ~psda & sda_i;
  assign stop_own  = (st == S_STO_A) | (st == S_STO_B) | (st == S_STO_C);
  assign arb_lost  = ((st != S_IDLE) & ~stop_own & stop_raw) |
                     ((st == S_HI) & scl_i & ~sda_i &
                      ((c_wr & (bitn < 4'd8) & sh[7]) | (c_rd & (bitn == 4'd8) & c_ack)));

  // data value driven during a bit (LO/HI states)
  always_comb begin
    if (bitn < 4'd8) drive = c_rd ? 1'b1 : sh[7];
    else             drive = c_wr ? 1'b1 : c_ack;
  end

  // bus line drive per state
  always_comb begin
    case (st)
      S_IDLE:  begin scl_c = ~held; sda_c = 1'b1; end
      S_STA_A: begin scl_c = ~held; sda_c = 1'b1; end
      S_STA_B: begin scl_c = 1'b1;  sda_c = 1'b1; end
      S_STA_C: begin scl_c = 1'b1;  sda_c = 1'b0; end
      S_STA_D: begin scl_c = 1'b0;  sda_c = 1'b0; end
      S_STO_A: begin scl_c = 1'b0;  sda_c = 1'b0; end
      S_STO_B: begin scl_c = 1'b1;  sda_c = 1'b0; end
      S_STO_C: begin scl_c = 1'b1;  sda_c = 1'b1; end
      S_LO:    begin scl_c = 1'b0;  sda_c = drive; end
      S_HI:    begin scl_c = 1'b1;  sda_c = drive; end
      default: begin scl_c = 1'b1;  sda_c = 1'b1; end
    endcase
  end

  // register read mux
  always_comb begin
    case (adr_i)
      3'd0:    rmux = prer[7:0];
      3'd1:    rmux = prer[15:8];
      3'd2:    rmux = {en, ien, 6'b000000};
      3'd3:    rmux = rxr;
      3'd4:    rmux = {rxack, busy, al, 3'b000, tip, ifl};
      default: rmux = 8'h00;
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      st     <= S_IDLE;
      prer   <= 16'hFFFF;
      en     <= 1'b0;
      ien    <= 1'b0;
      txr    <= 8'h00;
      rxr    <= 8'h00;
      sh     <= 8'h00;
      rxack  <= 1'b0;
      busy   <= 1'b0;
      al     <= 1'b0;
      tip    <= 1'b0;
      ifl    <= 1'b0;
      held   <= 1'b0;
      bitn   <= 4'd0;
      cnt    <= 17'd0;
      c_sta  <= 1'b0;
      c_sto  <= 1'b0;
      c_rd   <= 1'b0;
      c_wr   <= 1'b0;
      c_ack  <= 1'b0;
      psda   <= 1'b1;
      pscl   <= 1'b1;
      ack_o  <= 1'b0;
      dat_o  <= 8'h00;
    end else begin
      ack_o <= acc;
      psda  <= sda_i;
      pscl  <= scl_i;

      // bus monitor for BUSY
      if (start_raw)      busy <= 1'b1;
      else if (stop_raw)  busy <= 1'b0;

      // register access
      if (acc) begin
        dat_o <= rmux;
        if (we_i) begin
          case (adr_i)
            3'd0: prer[7:0]  <= dat_i;
            3'd1: prer[15:8] <= dat_i;
            3'd2: begin
              en  <= dat_i[7];
              ien <= dat_i[6];
            end
            3'd3: txr <= dat_i;
            3'd4: if (dat_i[0]) ifl <= 1'b0;
            default: ;
          endcase
        end
      end

      // command acceptance
      if (acc && we_i && (adr_i == 3'd4) && en && (st == S_IDLE) &&
          (dat_i[6] | dat_i[5] | dat_i[4])) begin
        c_sta <= dat_i[7];
        c_sto <= dat_i[6];
        c_rd  <= dat_i[5];
        c_wr  <= dat_i[4];
        c_ack <= dat_i[3];
        sh    <= txr;
        bitn  <= 4'd0;
        cnt   <= 17'd0;
        tip   <= dat_i[5] | dat_i[4];
        if (dat_i[7]) al <= 1'b0;
        if (dat_i[7])                 st <= S_STA_A;
        else if (dat_i[5] | dat_i[4]) st <= S_LO;
        else                          st <= S_STO_A;
      end
      // sequencing of an active command
      else if (st != S_IDLE) begin
        if (arb_lost) begin
          st   <= S_IDLE;
          al   <= 1'b1;
          ifl  <= 1'b1;
          tip  <= 1'b0;
          held <= 1'b0;
          cnt  <= 17'd0;
        end
        else if (scl_c && !scl_i) begin
          cnt <= 17'd0;
        end
        else if (cnt == tgt) begin
          cnt <= 17'd0;
          case (st)
            S_STA_A: st <= S_STA_B;
            S_STA_B: st <= S_STA_C;
            S_STA_C: st <= S_STA_D;
            S_STA_D: begin
              st   <= S_LO;
              bitn <= 4'd0;
            end
            S_STO_A: st <= S_STO_B;
            S_STO_B: st <= S_STO_C;
            S_STO_C: begin
              st   <= S_IDLE;
              ifl  <= 1'b1;
              tip  <= 1'b0;
              held <= 1'b0;
            end
            S_LO: st <= S_HI;
            S_HI: begin
              if (c_wr && (bitn == 4'd8)) rxack <= sda_i;
              if (bitn == 4'd8) begin
                if (c_rd) rxr <= sh;
                if (c_sto) begin
                  st <= S_STO_A;
                end else begin
                  st   <= S_IDLE;
                  ifl  <= 1'b1;
                  tip  <= 1'b0;
                  held <= 1'b1;
                end
              end else begin
                bitn <= bitn + 4'd1;
                st   <= S_LO;
                sh   <= {sh[6:0], c_rd ? sda_i : 1'b0};
              end
            end
            default: st <= S_IDLE;
          endcase
        end
        else begin
          cnt <= cnt + 17'd1;
        end
      end
    end
  end

endmodule
