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
    S_IDLE,
    S_RSTA0,
    S_RSTA1,
    S_STA0,
    S_STA1,
    S_BQ0,
    S_BQ1,
    S_BQ2,
    S_BQ3,
    S_STO0,
    S_STO1,
    S_STO2
  } state_t;

  state_t      state;
  logic [15:0] prer;
  logic        en, ien;
  logic [7:0]  txr, rxr, tsr, sreg;
  logic        c_sta, c_sto, c_rd, c_wr, c_ack;
  logic        rxack, busy, al, tip, ifl, hold;
  logic [15:0] cnt;
  logic [3:0]  bcnt;
  logic        prev_scl, prev_sda;
  logic        bsda, in_sto, count_en, pdone;
  logic        start_det, stop_det, chk_en, arb1, arb2, arb_cond, cmd_go;
  logic [7:0]  rd_mux;

  assign in_sto    = (state == S_STO0) | (state == S_STO1) | (state == S_STO2);
  assign bsda      = (bcnt == 4'd8) ? (c_rd ? c_ack : 1'b1) : (c_wr ? tsr[7] : 1'b1);
  assign count_en  = ~scl_o | scl_i;
  assign pdone     = count_en & (cnt == prer);
  assign start_det = scl_i & prev_scl & prev_sda & ~sda_i;
  assign stop_det  = scl_i & prev_scl & ~prev_sda & sda_i;
  assign chk_en    = (c_wr & (bcnt != 4'd8)) | (c_rd & (bcnt == 4'd8));
  assign arb1      = (state == S_BQ2) & pdone & chk_en & bsda & ~sda_i;
  assign arb2      = (state != S_IDLE) & ~in_sto & stop_det;
  assign arb_cond  = arb1 | arb2;
  assign cmd_go    = cyc_i & stb_i & ~ack_o & we_i & (adr_i == 3'd4) & en &
                     (dat_i[6] | dat_i[5] | dat_i[4]);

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

  // Bus line drivers (open-drain: 0 = pull low, 1 = release)
  always_comb begin
    scl_o = 1'b1;
    sda_o = 1'b1;
    case (state)
      S_IDLE:  begin scl_o = ~hold; sda_o = 1'b1; end
      S_RSTA0: begin scl_o = 1'b0; sda_o = 1'b1; end
      S_RSTA1: begin scl_o = 1'b1; sda_o = 1'b1; end
      S_STA0:  begin scl_o = 1'b1; sda_o = 1'b0; end
      S_STA1:  begin scl_o = 1'b0; sda_o = 1'b0; end
      S_BQ0:   begin scl_o = 1'b0; sda_o = bsda; end
      S_BQ1:   begin scl_o = 1'b1; sda_o = bsda; end
      S_BQ2:   begin scl_o = 1'b1; sda_o = bsda; end
      S_BQ3:   begin scl_o = 1'b0; sda_o = bsda; end
      S_STO0:  begin scl_o = 1'b0; sda_o = 1'b0; end
      S_STO1:  begin scl_o = 1'b1; sda_o = 1'b0; end
      S_STO2:  begin scl_o = 1'b1; sda_o = 1'b1; end
      default: begin scl_o = 1'b1; sda_o = 1'b1; end
    endcase
  end

  always_comb begin
    inta_o = ifl & ien;
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      state    <= S_IDLE;
      prer     <= 16'hFFFF;
      en       <= 1'b0;
      ien      <= 1'b0;
      txr      <= 8'h00;
      rxr      <= 8'h00;
      tsr      <= 8'h00;
      sreg     <= 8'h00;
      c_sta    <= 1'b0;
      c_sto    <= 1'b0;
      c_rd     <= 1'b0;
      c_wr     <= 1'b0;
      c_ack    <= 1'b0;
      rxack    <= 1'b0;
      busy     <= 1'b0;
      al       <= 1'b0;
      tip      <= 1'b0;
      ifl      <= 1'b0;
      hold     <= 1'b0;
      cnt      <= 16'd0;
      bcnt     <= 4'd0;
      prev_scl <= 1'b1;
      prev_sda <= 1'b1;
      ack_o    <= 1'b0;
      dat_o    <= 8'h00;
    end else begin
      prev_scl <= scl_i;
      prev_sda <= sda_i;
      if (start_det)
        busy <= 1'b1;
      else if (stop_det)
        busy <= 1'b0;

      // Register bus access
      ack_o <= 1'b0;
      if (cyc_i && stb_i && !ack_o) begin
        ack_o <= 1'b1;
        dat_o <= rd_mux;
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

      // Command engine
      if (cmd_go) begin
        c_sta <= dat_i[7];
        c_sto <= dat_i[6];
        c_rd  <= dat_i[5];
        c_wr  <= dat_i[4];
        c_ack <= dat_i[3];
        tsr   <= txr;
        bcnt  <= 4'd0;
        cnt   <= 16'd0;
        if (dat_i[5] | dat_i[4]) tip <= 1'b1;
        if (dat_i[7]) al <= 1'b0;
        if (dat_i[7])
          state <= hold ? S_RSTA0 : S_RSTA1;
        else if (dat_i[5] | dat_i[4])
          state <= S_BQ0;
        else
          state <= S_STO0;
      end else if (arb_cond) begin
        state <= S_IDLE;
        hold  <= 1'b0;
        tip   <= 1'b0;
        al    <= 1'b1;
        ifl   <= 1'b1;
      end else if (state != S_IDLE) begin
        if (count_en)
          cnt <= pdone ? 16'd0 : cnt + 16'd1;
        if (pdone) begin
          case (state)
            S_RSTA0: state <= S_RSTA1;
            S_RSTA1: state <= S_STA0;
            S_STA0: begin
              state <= S_STA1;
              hold  <= 1'b1;
            end
            S_STA1: begin
              if (c_rd | c_wr)
                state <= S_BQ0;
              else if (c_sto)
                state <= S_STO0;
              else begin
                state <= S_IDLE;
                tip   <= 1'b0;
                ifl   <= 1'b1;
              end
            end
            S_BQ0: state <= S_BQ1;
            S_BQ1: state <= S_BQ2;
            S_BQ2: begin
              if (c_rd && (bcnt != 4'd8))
                sreg <= {sreg[6:0], sda_i};
              if (c_wr && (bcnt == 4'd8))
                rxack <= sda_i;
              state <= S_BQ3;
            end
            S_BQ3: begin
              if (bcnt == 4'd8) begin
                if (c_rd)
                  rxr <= sreg;
                if (c_sto) begin
                  state <= S_STO0;
                end else begin
                  state <= S_IDLE;
                  tip   <= 1'b0;
                  ifl   <= 1'b1;
                end
              end else begin
                bcnt  <= bcnt + 4'd1;
                tsr   <= {tsr[6:0], 1'b0};
                state <= S_BQ0;
              end
            end
            S_STO0: state <= S_STO1;
            S_STO1: state <= S_STO2;
            S_STO2: begin
              hold  <= 1'b0;
              state <= S_IDLE;
              tip   <= 1'b0;
              ifl   <= 1'b1;
            end
            default: state <= S_IDLE;
          endcase
        end
      end
    end
  end

endmodule
