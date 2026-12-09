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

  typedef enum logic [1:0] {S_IDLE = 2'd0, S_SETUP = 2'd1, S_RUN = 2'd2} state_t;
  state_t state;

  // configuration / status registers
  logic       spe, spie, cpol, cpha, resv_c;
  logic [1:0] spr, espr, icnt, blk;
  logic [3:0] resv_e;
  logic       spif, wcol;

  // transfer engine
  logic [11:0] cnt, hp;
  logic [3:0]  h;
  logic [7:0]  txsh, rxsh;

  // FIFOs
  logic [7:0] wf [0:3];
  logic [7:0] rf [0:3];
  logic [1:0] wf_rd, wf_wr, rf_rd, rf_wr;
  logic [2:0] wf_cnt, rf_cnt;

  // combinational helpers
  logic       acc, wfull, wempty, rfull, rempty;
  logic       push_w, pop_w, push_r, pop_r, xfer_done, spe_nx, wcol_set;
  logic [7:0] rd_val;

  function automatic logic [11:0] half_period(input logic [3:0] code);
    case (code)
      4'd0:    half_period = 12'd1;
      4'd1:    half_period = 12'd2;
      4'd2:    half_period = 12'd4;
      4'd3:    half_period = 12'd16;
      4'd4:    half_period = 12'd32;
      4'd5:    half_period = 12'd8;
      4'd6:    half_period = 12'd64;
      4'd7:    half_period = 12'd128;
      4'd8:    half_period = 12'd256;
      4'd9:    half_period = 12'd512;
      4'd10:   half_period = 12'd1024;
      4'd11:   half_period = 12'd2048;
      default: half_period = 12'd2048;
    endcase
  endfunction

  always_comb begin
    acc    = cyc_i & stb_i & ~ack_o;
    wfull  = (wf_cnt == 3'd4);
    wempty = (wf_cnt == 3'd0);
    rfull  = (rf_cnt == 3'd4);
    rempty = (rf_cnt == 3'd0);
    hp     = half_period({espr, spr});
    push_w = acc & we_i & (adr_i == 2'd2) & spe & ~wfull;
    wcol_set = acc & we_i & (adr_i == 2'd2) & spe & wfull;
    pop_w  = (state == S_IDLE) & spe & ~wempty;
    xfer_done = (state == S_RUN) & (h == 4'd15) & (cnt == hp - 12'd1);
    push_r = xfer_done & ~rfull;
    pop_r  = acc & ~we_i & (adr_i == 2'd2) & ~rempty;
    spe_nx = (acc & we_i & (adr_i == 2'd0)) ? dat_i[6] : spe;
  end

  always_comb begin
    case (adr_i)
      2'd0:    rd_val = {spie, spe, resv_c, 1'b1, cpol, cpha, spr};
      2'd1:    rd_val = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
      2'd2:    rd_val = rf[rf_rd];
      default: rd_val = {icnt, resv_e, espr};
    endcase
  end

  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spe     <= 1'b0;
      spie    <= 1'b0;
      cpol    <= 1'b0;
      cpha    <= 1'b0;
      resv_c  <= 1'b0;
      spr     <= 2'd0;
      espr    <= 2'd0;
      icnt    <= 2'd0;
      resv_e  <= 4'd0;
      spif    <= 1'b0;
      wcol    <= 1'b0;
      blk     <= 2'd0;
      state   <= S_IDLE;
      cnt     <= 12'd0;
      h       <= 4'd0;
      txsh    <= 8'd0;
      rxsh    <= 8'd0;
      mosi_o  <= 1'b0;
      sck_o   <= 1'b0;
      ack_o   <= 1'b0;
      inta_o  <= 1'b0;
      dat_o   <= 8'd0;
      wf_rd   <= 2'd0;
      wf_wr   <= 2'd0;
      wf_cnt  <= 3'd0;
      rf_rd   <= 2'd0;
      rf_wr   <= 2'd0;
      rf_cnt  <= 3'd0;
    end else begin
      ack_o  <= acc;
      inta_o <= spif & spie;
      if (acc) dat_o <= rd_val;

      // bus register writes (clears of flags happen here)
      if (acc & we_i) begin
        case (adr_i)
          2'd0: begin
            spie   <= dat_i[7];
            spe    <= dat_i[6];
            resv_c <= dat_i[5];
            cpol   <= dat_i[3];
            cpha   <= dat_i[2];
            spr    <= dat_i[1:0];
          end
          2'd1: begin
            if (dat_i[7]) spif <= 1'b0;
            if (dat_i[6]) wcol <= 1'b0;
          end
          2'd3: begin
            espr   <= dat_i[1:0];
            resv_e <= dat_i[5:2];
            icnt   <= dat_i[7:6];
          end
          default: ;
        endcase
      end

      // write FIFO
      if (push_w) begin
        wf[wf_wr] <= dat_i;
        wf_wr     <= wf_wr + 2'd1;
      end
      if (pop_w) wf_rd <= wf_rd + 2'd1;
      if (push_w & ~pop_w)      wf_cnt <= wf_cnt + 3'd1;
      else if (pop_w & ~push_w) wf_cnt <= wf_cnt - 3'd1;

      // read FIFO
      if (push_r) begin
        rf[rf_wr] <= rxsh;
        rf_wr     <= rf_wr + 2'd1;
      end
      if (pop_r) rf_rd <= rf_rd + 2'd1;
      if (push_r & ~pop_r)      rf_cnt <= rf_cnt + 3'd1;
      else if (pop_r & ~push_r) rf_cnt <= rf_cnt - 3'd1;

      // write collision flag
      if (wcol_set) wcol <= 1'b1;

      // block counter / interrupt flag
      if (xfer_done) begin
        if (blk == icnt) begin
          blk  <= 2'd0;
          spif <= 1'b1;
        end else begin
          blk <= blk + 2'd1;
        end
      end

      // transfer engine
      case (state)
        S_IDLE: begin
          sck_o <= cpol;
          if (pop_w) begin
            mosi_o <= wf[wf_rd][7];
            txsh   <= {wf[wf_rd][6:0], 1'b0};
            cnt    <= 12'd0;
            state  <= S_SETUP;
          end
        end

        S_SETUP: begin
          if (cnt == hp - 12'd1) begin
            cnt   <= 12'd0;
            h     <= 4'd0;
            sck_o <= ~cpol;
            state <= S_RUN;
          end else begin
            cnt <= cnt + 12'd1;
          end
        end

        S_RUN: begin
          if (cnt == hp - 12'd1) begin
            cnt <= 12'd0;
            if (h == 4'd15) begin
              sck_o <= cpol;
              state <= S_IDLE;
            end else begin
              h     <= h + 4'd1;
              sck_o <= cpol ^ h[0];
              // sample on entering an odd half-period (trailing edge)
              if (~h[0]) rxsh <= {rxsh[6:0], miso_i};
              // shift out next bit at trailing (CPHA=0) or leading (CPHA=1) edge
              if (cpha ? h[0] : ~h[0]) begin
                mosi_o <= txsh[7];
                txsh   <= {txsh[6:0], 1'b0};
              end
            end
          end else begin
            cnt <= cnt + 12'd1;
          end
        end

        default: state <= S_IDLE;
      endcase

      // read FIFO pointer handled above; disable clears everything (highest priority)
      if (!spe_nx) begin
        state  <= S_IDLE;
        sck_o  <= 1'b0;
        cnt    <= 12'd0;
        h      <= 4'd0;
        spif   <= 1'b0;
        wcol   <= 1'b0;
        blk    <= 2'd0;
        wf_rd  <= 2'd0;
        wf_wr  <= 2'd0;
        wf_cnt <= 3'd0;
        rf_rd  <= 2'd0;
        rf_wr  <= 2'd0;
        rf_cnt <= 3'd0;
      end
    end
  end

endmodule
