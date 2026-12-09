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

  typedef enum logic [1:0] {S_IDLE = 2'd0, S_BUSY = 2'd1, S_GAP = 2'd2} st_t;
  st_t st;

  logic [7:0]  spcr, sper;
  logic        spif, wcol;
  logic [7:0]  wf_mem [0:3];
  logic [7:0]  rf_mem [0:3];
  logic [1:0]  wf_wp, wf_rp, rf_wp, rf_rp;
  logic [2:0]  wf_cnt, rf_cnt;
  logic [7:0]  tx, rx;
  logic        p;
  logic [11:0] cnt, hm1;
  logic [3:0]  ecnt;
  logic [1:0]  bc;

  logic       spe, cpol, cpha, spie;
  logic [1:0] icnt;
  logic       acc, spe_new, wrap, busy_wrap, smp, last_smp, last_tick, pop_en;
  logic       wf_push, wf_pop, rf_push, rf_pop;
  logic [7:0] rd_val;

  assign spe  = spcr[6];
  assign cpol = spcr[3];
  assign cpha = spcr[2];
  assign spie = spcr[7];
  assign icnt = sper[7:6];

  assign acc      = cyc_i & stb_i & ~ack_o;
  assign spe_new = (acc && we_i && (adr_i == 2'd0)) ? dat_i[6] : spe;

  assign wrap      = (cnt == hm1);
  assign busy_wrap = (st == S_BUSY) && wrap;
  assign smp       = busy_wrap && (cpha ? ecnt[0] : ~ecnt[0]);
  assign last_smp  = smp && (cpha ? (ecnt == 4'd15) : (ecnt == 4'd14));
  assign last_tick = busy_wrap && (ecnt == 4'd15);

  assign pop_en  = spe && !p && (wf_cnt != 3'd0) && ((st != S_BUSY) || last_tick);
  assign wf_push = acc && we_i && (adr_i == 2'd2) && spe && (wf_cnt != 3'd4);
  assign wf_pop  = pop_en;
  assign rf_push = last_smp;
  assign rf_pop  = acc && !we_i && (adr_i == 2'd2);

  // half-period length minus one, selected by rate code {ESPR, SPR}
  always_comb begin
    case ({sper[1:0], spcr[1:0]})
      4'b0000: hm1 = 12'd0;
      4'b0001: hm1 = 12'd1;
      4'b0010: hm1 = 12'd3;
      4'b0011: hm1 = 12'd15;
      4'b0100: hm1 = 12'd31;
      4'b0101: hm1 = 12'd7;
      4'b0110: hm1 = 12'd63;
      4'b0111: hm1 = 12'd127;
      4'b1000: hm1 = 12'd255;
      4'b1001: hm1 = 12'd511;
      4'b1010: hm1 = 12'd1023;
      4'b1011: hm1 = 12'd2047;
      default: hm1 = 12'd0;
    endcase
  end

  // value a bus read returns
  always_comb begin
    case (adr_i)
      2'd0:    rd_val = {spcr[7], spcr[6], spcr[5], 1'b1, spcr[3:0]};
      2'd1:    rd_val = {spif, wcol, 2'b00, (wf_cnt == 3'd4), (wf_cnt == 3'd0),
                         (rf_cnt == 3'd4), (rf_cnt == 3'd0)};
      2'd2:    rd_val = rf_mem[rf_rp];
      default: rd_val = sper;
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
      st     <= S_IDLE;
      cnt    <= '0;
      ecnt   <= '0;
      bc     <= '0;
      p      <= 1'b0;
      tx     <= '0;
      rx     <= '0;
      wf_wp  <= '0;
      wf_rp  <= '0;
      wf_cnt <= '0;
      rf_wp  <= '0;
      rf_rp  <= '0;
      rf_cnt <= '0;
    end else begin
      ack_o  <= acc;
      inta_o <= spif & spie;
      if (acc) dat_o <= rd_val;

      // bus writes to control registers
      if (acc && we_i) begin
        case (adr_i)
          2'd0: spcr <= dat_i;
          2'd1: begin
            if (dat_i[7]) spif <= 1'b0;
            if (dat_i[6]) wcol <= 1'b0;
          end
          2'd3: sper <= dat_i;
          default: ;
        endcase
      end
      if (acc && we_i && (adr_i == 2'd2) && spe && (wf_cnt == 3'd4))
        wcol <= 1'b1;

      if (!spe_new) begin
        // disabled: everything cleared
        wf_wp  <= '0;
        wf_rp  <= '0;
        wf_cnt <= '0;
        rf_wp  <= '0;
        rf_rp  <= '0;
        rf_cnt <= '0;
        spif   <= 1'b0;
        wcol   <= 1'b0;
        st     <= S_IDLE;
        p      <= 1'b0;
        bc     <= '0;
        cnt    <= '0;
        ecnt   <= '0;
        sck_o  <= 1'b0;
      end else begin
        // write FIFO
        if (wf_push) begin
          wf_mem[wf_wp] <= dat_i;
          wf_wp <= wf_wp + 2'd1;
        end
        if (wf_pop) wf_rp <= wf_rp + 2'd1;
        wf_cnt <= wf_cnt + {2'b0, wf_push} - {2'b0, wf_pop};

        // read FIFO
        if (rf_push) begin
          rf_mem[rf_wp] <= {rx[6:0], miso_i};
          rf_wp <= rf_wp + 2'd1;
        end
        if (rf_pop) rf_rp <= rf_rp + 2'd1;
        rf_cnt <= rf_cnt + {2'b0, rf_push} - {2'b0, rf_pop};

        // SPIF block counter
        if (last_smp) begin
          if (bc == icnt) begin
            spif <= 1'b1;
            bc   <= 2'd0;
          end else begin
            bc <= bc + 2'd1;
          end
        end

        // transfer engine
        case (st)
          S_BUSY: begin
            if (wrap) begin
              cnt   <= '0;
              sck_o <= ~sck_o;
              ecnt  <= ecnt + 4'd1;
              if (ecnt == 4'd15) st <= S_GAP;
              if (smp) begin
                rx <= {rx[6:0], miso_i};
              end else begin
                mosi_o <= tx[7];
                tx     <= {tx[6:0], 1'b0};
              end
            end else begin
              cnt <= cnt + 12'd1;
            end
          end
          S_GAP: begin
            sck_o <= cpol;
            if (wrap) begin
              st  <= S_IDLE;
              cnt <= '0;
            end else begin
              cnt <= cnt + 12'd1;
            end
          end
          default: begin
            sck_o <= cpol;
            cnt   <= '0;
            if (p) begin
              st   <= S_BUSY;
              ecnt <= '0;
              p    <= 1'b0;
              if (!cpha) begin
                mosi_o <= tx[7];
                tx     <= {tx[6:0], 1'b0};
              end
            end
          end
        endcase

        // load next byte from write FIFO into the transmit register
        if (wf_pop) begin
          tx <= wf_mem[wf_rp];
          p  <= 1'b1;
        end
      end
    end
  end

endmodule
