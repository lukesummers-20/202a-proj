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

  typedef struct packed {
    logic       spie;
    logic       spe;
    logic       rsv;
    logic       mstr;
    logic       cpol;
    logic       cpha;
    logic [1:0] spr;
  } spcr_t;

  typedef struct packed {
    logic [1:0] icnt;
    logic [3:0] rsv;
    logic [1:0] espr;
  } sper_t;

  spcr_t spcr_q, spcr_n;
  sper_t sper_q;

  logic [7:0] wmem [0:3];
  logic [7:0] rmem [0:3];
  logic [1:0] wwr, wrd, rwr, rrd;
  logic [2:0] wcnt, rcnt;

  logic        busy;
  logic [11:0] hcnt, hlim;
  logic [3:0]  ecnt;
  logic [7:0]  txsh, rxsh;
  logic [1:0]  tcnt;
  logic        spif, wcol;

  logic acc, wr_acc, rd_acc;
  logic wfull, wempty, rfull, rempty;
  logic en_n, start, eng_done;
  logic wpush, wpop, rpush, rpop, wcol_set;
  logic [7:0] whead, rx_byte, read_mux;

  always_comb begin
    acc      = cyc_i & stb_i & ~ack_o;
    wr_acc   = acc & we_i;
    rd_acc   = acc & ~we_i;
    wfull    = (wcnt == 3'd4);
    wempty   = (wcnt == 3'd0);
    rfull    = (rcnt == 3'd4);
    rempty   = (rcnt == 3'd0);

    spcr_n = spcr_q;
    if (wr_acc && (adr_i == 2'd0))
      spcr_n = spcr_t'({dat_i[7:5], 1'b1, dat_i[3:0]});
    en_n = spcr_n.spe;

    eng_done  = busy && (hcnt == hlim) && (ecnt == 4'd15);
    start     = en_n && !busy && !wempty;
    wpush     = wr_acc && (adr_i == 2'd2) && spcr_q.spe && en_n && !wfull;
    wcol_set  = wr_acc && (adr_i == 2'd2) && wfull;
    wpop      = start;
    rpush     = eng_done && en_n;
    rpop      = rd_acc && (adr_i == 2'd2) && !rempty;

    whead   = wmem[wrd];
    rx_byte = {rxsh[6:0], miso_i};

    // half-period count minus one, from rate code {ESPR, SPR}
    case ({sper_q.espr, spcr_q.spr})
      4'd0:    hlim = 12'd0;
      4'd1:    hlim = 12'd1;
      4'd2:    hlim = 12'd3;
      4'd3:    hlim = 12'd15;
      4'd4:    hlim = 12'd31;
      4'd5:    hlim = 12'd7;
      4'd6:    hlim = 12'd63;
      4'd7:    hlim = 12'd127;
      4'd8:    hlim = 12'd255;
      4'd9:    hlim = 12'd511;
      4'd10:   hlim = 12'd1023;
      4'd11:   hlim = 12'd2047;
      default: hlim = 12'd2047;
    endcase

    case (adr_i)
      2'd0:    read_mux = spcr_q;
      2'd1:    read_mux = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
      2'd2:    read_mux = rmem[rrd];
      default: read_mux = sper_q;
    endcase
  end

  // Write FIFO and read FIFO
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      wwr  <= 2'd0;
      wrd  <= 2'd0;
      rwr  <= 2'd0;
      rrd  <= 2'd0;
      wcnt <= 3'd0;
      rcnt <= 3'd0;
    end else if (!en_n) begin
      wwr  <= 2'd0;
      wrd  <= 2'd0;
      rwr  <= 2'd0;
      rrd  <= 2'd0;
      wcnt <= 3'd0;
      rcnt <= 3'd0;
    end else begin
      if (wpush) begin
        wmem[wwr] <= dat_i;
        wwr <= wwr + 2'd1;
      end
      if (wpop) wrd <= wrd + 2'd1;
      if (wpush && !wpop)      wcnt <= wcnt + 3'd1;
      else if (!wpush && wpop) wcnt <= wcnt - 3'd1;

      if (rpush) begin
        rmem[rwr] <= rx_byte;
        rwr <= rwr + 2'd1;
      end
      if (rpop) rrd <= rrd + 2'd1;
      if (rpush && !rpop)      rcnt <= rcnt + 3'd1;
      else if (!rpush && rpop) rcnt <= rcnt - 3'd1;
    end
  end

  // Registers, SPI engine, status and bus response
  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr_q <= spcr_t'(8'h10);
      sper_q <= '0;
      ack_o  <= 1'b0;
      dat_o  <= '0;
      inta_o <= 1'b0;
      sck_o  <= 1'b0;
      mosi_o <= 1'b0;
      busy   <= 1'b0;
      hcnt   <= '0;
      ecnt   <= '0;
      txsh   <= '0;
      rxsh   <= '0;
      tcnt   <= '0;
      spif   <= 1'b0;
      wcol   <= 1'b0;
    end else begin
      spcr_q <= spcr_n;
      if (wr_acc && (adr_i == 2'd3)) sper_q <= dat_i;
      ack_o  <= acc;
      inta_o <= spif & spcr_q.spie;
      if (rd_acc) dat_o <= read_mux;

      if (!en_n) begin
        busy  <= 1'b0;
        hcnt  <= '0;
        ecnt  <= '0;
        sck_o <= 1'b0;
        tcnt  <= '0;
        spif  <= 1'b0;
        wcol  <= 1'b0;
      end else begin
        // bus clears of flags
        if (wr_acc && (adr_i == 2'd1)) begin
          if (dat_i[7]) spif <= 1'b0;
          if (dat_i[6]) wcol <= 1'b0;
        end
        if (wcol_set) wcol <= 1'b1;

        // block counting for SPIF (set wins over clear)
        if (eng_done) begin
          if (tcnt == sper_q.icnt) begin
            spif <= 1'b1;
            tcnt <= 2'd0;
          end else begin
            tcnt <= tcnt + 2'd1;
          end
        end

        if (busy) begin
          if (hcnt == hlim) begin
            hcnt  <= '0;
            sck_o <= ~sck_o;
            ecnt  <= ecnt + 4'd1;
            if (!ecnt[0]) begin
              // leading edge
              if (spcr_q.cpha) begin
                mosi_o <= txsh[7];
                txsh   <= txsh << 1;
              end
            end else begin
              // trailing edge: sample MISO
              rxsh <= {rxsh[6:0], miso_i};
              if (!spcr_q.cpha && (ecnt != 4'd15)) begin
                mosi_o <= txsh[7];
                txsh   <= txsh << 1;
              end
              if (ecnt == 4'd15) busy <= 1'b0;
            end
          end else begin
            hcnt <= hcnt + 12'd1;
          end
        end else if (start) begin
          busy <= 1'b1;
          hcnt <= '0;
          ecnt <= '0;
          if (!spcr_q.cpha) begin
            mosi_o <= whead[7];
            txsh   <= whead << 1;
          end else begin
            txsh <= whead;
          end
        end else begin
          sck_o <= spcr_n.cpol;
        end
      end
    end
  end

endmodule
