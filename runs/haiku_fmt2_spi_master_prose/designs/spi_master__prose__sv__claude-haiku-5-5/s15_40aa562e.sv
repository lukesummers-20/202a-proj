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

  typedef enum logic [1:0] {S_IDLE = 2'd0, S_START = 2'd1, S_RUN = 2'd2} state_t;

  state_t      state;
  logic [7:0]  spcr, sper;
  logic        spif, wcol;
  logic [7:0]  wf_mem [0:3];
  logic [7:0]  rf_mem [0:3];
  logic [1:0]  wf_rd, wf_wr, rf_rd, rf_wr;
  logic [2:0]  wf_cnt, rf_cnt;
  logic [3:0]  k;
  logic [11:0] cnt;
  logic [11:0] half;
  logic [7:0]  txs, rxs;
  logic [1:0]  xcnt;

  logic       spe, cpol, cpha, spie;
  logic [1:0] icnt;
  logic       acc, wr_acc, rd_acc;
  logic       wf_push, wf_pop, rf_push, rf_pop;
  logic [7:0] rdval;

  always_comb begin
    spe    = spcr[6];
    cpha   = spcr[2];
    cpol   = spcr[3];
    spie   = spcr[7];
    icnt   = sper[7:6];
    acc    = cyc_i & stb_i & ~ack_o;
    wr_acc = acc & we_i;
    rd_acc = acc & ~we_i;
    wf_pop  = (state == S_IDLE) & (wf_cnt != 3'd0);
    wf_push = wr_acc & (adr_i == 2'd2) & spe & (wf_cnt != 3'd4);
    rf_push = (state == S_RUN) & (cnt == half - 12'd1) & (k == 4'd15);
    rf_pop  = rd_acc & (adr_i == 2'd2);
  end

  always_comb begin
    case ({sper[1:0], spcr[1:0]})
      4'd0:    half = 12'd1;
      4'd1:    half = 12'd2;
      4'd2:    half = 12'd4;
      4'd3:    half = 12'd16;
      4'd4:    half = 12'd32;
      4'd5:    half = 12'd8;
      4'd6:    half = 12'd64;
      4'd7:    half = 12'd128;
      4'd8:    half = 12'd256;
      4'd9:    half = 12'd512;
      4'd10:   half = 12'd1024;
      4'd11:   half = 12'd2048;
      default: half = 12'd1;
    endcase
  end

  always_comb begin
    case (adr_i)
      2'd0:    rdval = {spcr[7:5], 1'b1, spcr[3:0]};
      2'd1:    rdval = {spif, wcol, 2'b00, (wf_cnt == 3'd4), (wf_cnt == 3'd0),
                        (rf_cnt == 3'd4), (rf_cnt == 3'd0)};
      2'd2:    rdval = rf_mem[rf_rd];
      default: rdval = sper;
    endcase
  end

  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr   <= 8'h10;
      sper   <= 8'h00;
      spif   <= 1'b0;
      wcol   <= 1'b0;
      ack_o  <= 1'b0;
      inta_o <= 1'b0;
      dat_o  <= 8'h00;
      sck_o  <= 1'b0;
      mosi_o <= 1'b0;
      wf_rd  <= '0;
      wf_wr  <= '0;
      wf_cnt <= '0;
      rf_rd  <= '0;
      rf_wr  <= '0;
      rf_cnt <= '0;
      state  <= S_IDLE;
      k      <= '0;
      cnt    <= '0;
      txs    <= '0;
      rxs    <= '0;
      xcnt   <= '0;
    end else begin
      ack_o  <= acc;
      inta_o <= spif & spie;
      if (acc) dat_o <= rdval;

      // register writes
      if (acc && we_i) begin
        if (adr_i == 2'd0) spcr <= dat_i;
        if (adr_i == 2'd3) sper <= dat_i;
      end
      if (wr_acc && adr_i == 2'd1) begin
        if (dat_i[7]) spif <= 1'b0;
        if (dat_i[6]) wcol <= 1'b0;
      end
      if (wr_acc && adr_i == 2'd2 && spe && (wf_cnt == 3'd4)) wcol <= 1'b1;

      if (!spe) begin
        // disabled: clear FIFOs, flags, counters, abandon transfer
        wf_rd  <= '0;
        wf_wr  <= '0;
        wf_cnt <= '0;
        rf_rd  <= '0;
        rf_wr  <= '0;
        rf_cnt <= '0;
        spif   <= 1'b0;
        wcol   <= 1'b0;
        xcnt   <= '0;
        state  <= S_IDLE;
        sck_o  <= 1'b0;
        k      <= '0;
        cnt    <= '0;
      end else begin
        // write FIFO
        if (wf_push) begin
          wf_mem[wf_wr] <= dat_i;
          wf_wr <= wf_wr + 2'd1;
        end
        if (wf_pop) wf_rd <= wf_rd + 2'd1;
        wf_cnt <= wf_cnt + {2'b0, wf_push} - {2'b0, wf_pop};

        // read FIFO
        if (rf_push) begin
          rf_mem[rf_wr] <= rxs;
          rf_wr <= rf_wr + 2'd1;
        end
        if (rf_pop) rf_rd <= rf_rd + 2'd1;
        rf_cnt <= rf_cnt + {2'b0, rf_push} - {2'b0, rf_pop};

        // transfer engine
        case (state)
          S_IDLE: begin
            sck_o <= cpol;
            if (wf_pop) begin
              mosi_o <= wf_mem[wf_rd][7];
              txs    <= {wf_mem[wf_rd][6:0], 1'b0};
              state  <= S_START;
            end
          end

          S_START: begin
            sck_o <= ~cpol;
            k     <= '0;
            cnt   <= '0;
            state <= S_RUN;
          end

          S_RUN: begin
            if (cnt == half - 12'd1) begin
              cnt <= '0;
              if (k == 4'd15) begin
                state <= S_IDLE;
                if (xcnt == icnt) begin
                  spif <= 1'b1;
                  xcnt <= '0;
                end else begin
                  xcnt <= xcnt + 2'd1;
                end
              end else begin
                k     <= k + 4'd1;
                sck_o <= ~sck_o;
                if (!k[0]) begin
                  // new half is odd: trailing edge
                  rxs <= {rxs[6:0], miso_i};
                  if (!cpha) begin
                    mosi_o <= txs[7];
                    txs    <= {txs[6:0], 1'b0};
                  end
                end else begin
                  // new half is even: leading edge
                  if (cpha) begin
                    mosi_o <= txs[7];
                    txs    <= {txs[6:0], 1'b0};
                  end
                end
              end
            end else begin
              cnt <= cnt + 12'd1;
            end
          end

          default: state <= S_IDLE;
        endcase
      end
    end
  end

endmodule
