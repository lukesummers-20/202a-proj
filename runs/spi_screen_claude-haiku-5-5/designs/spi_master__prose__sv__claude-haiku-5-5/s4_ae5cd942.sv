module spi_master (
    input  logic       clk_i,   // system clock
    input  logic       rst_i,   // active-LOW asynchronous reset
    input  logic       cyc_i,   // bus cycle valid
    input  logic       stb_i,   // bus strobe
    input  logic [1:0] adr_i,   // register address
    input  logic       we_i,    // 1 = write, 0 = read
    input  logic [7:0] dat_i,   // write data
    output logic [7:0] dat_o,   // read data
    output logic       ack_o,   // bus acknowledge
    output logic       inta_o,  // interrupt request
    output logic       sck_o,   // SPI clock
    output logic       mosi_o,  // SPI data out (master out, slave in)
    input  logic       miso_i   // SPI data in (master in, slave out)
);

  typedef enum logic [1:0] {S_IDLE, S_START, S_HP} state_t;

  state_t st;
  logic [7:0] spcr, sper;
  logic       spif, wcol, ack;
  logic [7:0] wf_mem [0:3];
  logic [7:0] rf_mem [0:3];
  logic [1:0] wf_rd, wf_wr, rf_rd, rf_wr;
  logic [2:0] wf_cnt, rf_cnt;
  logic [3:0] hp;
  logic [11:0] cnt;
  logic [7:0] txsh, rxsh;
  logic [1:0] tcnt;

  // combinational helpers
  logic       spe, cpol, cpha;
  logic [1:0] icnt;
  logic [3:0] code;
  logic [11:0] half_v, hm1;
  logic       wf_empty, wf_full, rf_empty, rf_full;
  logic       bus_acc, wf_push, wcol_set, wf_pop, rf_pop, last_edge;
  logic [7:0] rx_nxt;
  logic [7:0] rd_val;

  always_comb begin
    spe   = spcr[6];
    cpol  = spcr[3];
    cpha  = spcr[2];
    icnt  = sper[7:6];
    code  = {sper[1:0], spcr[1:0]};

    case (code)
      4'd0:    half_v = 12'd1;
      4'd1:    half_v = 12'd2;
      4'd2:    half_v = 12'd4;
      4'd3:    half_v = 12'd16;
      4'd4:    half_v = 12'd32;
      4'd5:    half_v = 12'd8;
      4'd6:    half_v = 12'd64;
      4'd7:    half_v = 12'd128;
      4'd8:    half_v = 12'd256;
      4'd9:    half_v = 12'd512;
      4'd10:   half_v = 12'd1024;
      4'd11:   half_v = 12'd2048;
      default: half_v = 12'd1;
    endcase
    hm1 = half_v - 12'd1;

    wf_empty = (wf_cnt == 3'd0);
    wf_full  = (wf_cnt == 3'd4);
    rf_empty = (rf_cnt == 3'd0);
    rf_full  = (rf_cnt == 3'd4);

    bus_acc   = cyc_i & stb_i & ~ack;
    wf_push   = bus_acc & we_i & (adr_i == 2'd2) & spe & ~wf_full;
    wcol_set  = bus_acc & we_i & (adr_i == 2'd2) & spe & wf_full;
    wf_pop    = (st == S_IDLE) & spe & ~wf_empty;
    rf_pop    = bus_acc & ~we_i & (adr_i == 2'd2);
    last_edge = (st == S_HP) & (cnt == 12'd0) & (hp == 4'd14) & spe;
    rx_nxt    = {rxsh[6:0], miso_i};

    case (adr_i)
      2'd0:    rd_val = {spcr[7:5], 1'b1, spcr[3:0]};
      2'd1:    rd_val = {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
      2'd2:    rd_val = rf_mem[rf_rd];
      2'd3:    rd_val = sper;
      default: rd_val = 8'h00;
    endcase

    inta_o = spif & spcr[7];
  end

  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr   <= 8'h10;
      sper   <= 8'h00;
      spif   <= 1'b0;
      wcol   <= 1'b0;
      ack    <= 1'b0;
      dat_o  <= 8'h00;
      wf_rd  <= 2'd0;
      wf_wr  <= 2'd0;
      wf_cnt <= 3'd0;
      rf_rd  <= 2'd0;
      rf_wr  <= 2'd0;
      rf_cnt <= 3'd0;
      st     <= S_IDLE;
      hp     <= 4'd0;
      cnt    <= 12'd0;
      txsh   <= 8'h00;
      rxsh   <= 8'h00;
      mosi_o <= 1'b0;
      sck_o  <= 1'b0;
      tcnt   <= 2'd0;
    end else begin
      // bus interface
      ack <= bus_acc;
      if (bus_acc) dat_o <= rd_val;
      if (bus_acc && we_i && adr_i == 2'd0) spcr <= dat_i;
      if (bus_acc && we_i && adr_i == 2'd3) sper <= dat_i;

      if (!spe) begin
        // disabled: clear everything
        spif   <= 1'b0;
        wcol   <= 1'b0;
        tcnt   <= 2'd0;
        st     <= S_IDLE;
        hp     <= 4'd0;
        cnt    <= 12'd0;
        sck_o  <= 1'b0;
        wf_rd  <= 2'd0;
        wf_wr  <= 2'd0;
        wf_cnt <= 3'd0;
        rf_rd  <= 2'd0;
        rf_wr  <= 2'd0;
        rf_cnt <= 3'd0;
      end else begin
        // SPSR write clears flags
        if (bus_acc && we_i && adr_i == 2'd1) begin
          if (dat_i[7]) spif <= 1'b0;
          if (dat_i[6]) wcol <= 1'b0;
        end
        if (wcol_set) wcol <= 1'b1;

        // block completion counting and SPIF
        if (last_edge) begin
          if (tcnt == icnt) begin
            tcnt <= 2'd0;
            spif <= 1'b1;
          end else begin
            tcnt <= tcnt + 2'd1;
          end
        end

        // write FIFO
        if (wf_push) begin
          wf_mem[wf_wr] <= dat_i;
          wf_wr <= wf_wr + 2'd1;
        end
        if (wf_pop) wf_rd <= wf_rd + 2'd1;
        if (wf_push && !wf_pop)      wf_cnt <= wf_cnt + 3'd1;
        else if (wf_pop && !wf_push) wf_cnt <= wf_cnt - 3'd1;

        // read FIFO
        if (last_edge) begin
          rf_mem[rf_wr] <= rx_nxt;
          rf_wr <= rf_wr + 2'd1;
        end
        if (rf_pop) rf_rd <= rf_rd + 2'd1;
        if (last_edge && !rf_pop)      rf_cnt <= rf_cnt + 3'd1;
        else if (rf_pop && !last_edge) rf_cnt <= rf_cnt - 3'd1;

        // transfer engine
        case (st)
          S_IDLE: begin
            sck_o <= cpol;
            if (wf_pop) begin
              mosi_o <= wf_mem[wf_rd][7];
              txsh   <= {wf_mem[wf_rd][6:0], 1'b0};
              st     <= S_START;
            end
          end
          S_START: begin
            sck_o <= ~cpol;
            cnt   <= hm1;
            hp    <= 4'd0;
            st    <= S_HP;
          end
          S_HP: begin
            if (cnt != 12'd0) begin
              cnt <= cnt - 12'd1;
            end else begin
              cnt <= hm1;
              if (hp == 4'd15) begin
                st <= S_IDLE;
              end else begin
                sck_o <= ~sck_o;
                hp    <= hp + 4'd1;
                if (!hp[0]) begin
                  // next half-period is a trailing edge: sample miso
                  rxsh <= rx_nxt;
                  if (!cpha) begin
                    mosi_o <= txsh[7];
                    txsh   <= {txsh[6:0], 1'b0};
                  end
                end else begin
                  // next half-period is a leading edge
                  if (cpha) begin
                    mosi_o <= txsh[7];
                    txsh   <= {txsh[6:0], 1'b0};
                  end
                end
              end
            end
          end
          default: st <= S_IDLE;
        endcase
      end
    end
  end

endmodule
