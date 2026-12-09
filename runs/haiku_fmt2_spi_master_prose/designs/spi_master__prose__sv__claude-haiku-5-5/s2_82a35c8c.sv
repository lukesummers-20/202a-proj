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

  typedef enum logic {S_IDLE = 1'b0, S_RUN = 1'b1} st_t;

  st_t        st;
  logic [7:0] spcr, sper;
  logic       spif, wcol;
  logic [1:0] xcnt;
  logic       ack_r;
  logic [7:0] dat_r;

  logic [7:0] wmem [0:3];
  logic [1:0] wrp, wwp;
  logic [2:0] wcnt;

  logic [7:0] rmem [0:3];
  logic [1:0] rrp, rwp;
  logic [2:0] rcnt;

  logic [10:0] hcnt;
  logic [3:0]  eidx;
  logic [7:0]  tx_sh, rx_sh;
  logic        mosi_r, sck_r;

  // Combinational helpers
  logic       spe, cpol, cpha;
  logic [3:0] code;
  logic [10:0] hm1;
  logic [1:0] icnt;
  logic       wfull, wempty, rfull, rempty;
  logic [7:0] whead, rhead;
  logic [7:0] rd_val;
  logic       acc, wr_spdr, wpush, wpop, wcol_set, rpush, rpop;
  logic       start, toggle, finish, leading;
  logic [7:0] rx_full;

  always_comb begin
    spe    = spcr[6];
    cpol   = spcr[3];
    cpha   = spcr[2];
    code   = {sper[1:0], spcr[1:0]};
    icnt   = sper[7:6];
    wfull  = (wcnt == 3'd4);
    wempty = (wcnt == 3'd0);
    rfull  = (rcnt == 3'd4);
    rempty = (rcnt == 3'd0);
    whead  = wmem[wrp];
    rhead  = rmem[rrp];
    leading = (eidx[0] == 1'b0);

    case (code)
      4'd0:    hm1 = 11'd0;
      4'd1:    hm1 = 11'd1;
      4'd2:    hm1 = 11'd3;
      4'd3:    hm1 = 11'd15;
      4'd4:    hm1 = 11'd31;
      4'd5:    hm1 = 11'd7;
      4'd6:    hm1 = 11'd63;
      4'd7:    hm1 = 11'd127;
      4'd8:    hm1 = 11'd255;
      4'd9:    hm1 = 11'd511;
      4'd10:   hm1 = 11'd1023;
      4'd11:   hm1 = 11'd2047;
      default: hm1 = 11'd0;
    endcase

    rd_val = 8'h00;
    case (adr_i)
      2'd0:    rd_val = spcr;
      2'd1:    rd_val = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
      2'd2:    rd_val = rhead;
      default: rd_val = sper;
    endcase

    acc      = cyc_i && stb_i && !ack_r;
    wr_spdr  = acc && we_i && (adr_i == 2'd2);
    wpush    = wr_spdr && spe && !wfull;
    wcol_set = wr_spdr && spe && wfull;
    rpop     = acc && !we_i && (adr_i == 2'd2) && !rempty;

    start    = (st == S_IDLE) && spe && !wempty;
    toggle   = spe && (st == S_RUN) && (hcnt == 11'd0);
    finish   = toggle && (eidx == 4'd15);
    rpush    = finish;
    wpop     = start;
    rx_full  = {rx_sh[6:0], miso_i};

    ack_o    = ack_r;
    dat_o    = dat_r;
    mosi_o   = mosi_r;
    sck_o    = sck_r & spe;
    inta_o   = spif & spcr[7];
  end

  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr  <= 8'h10;
      sper  <= 8'h00;
      spif  <= 1'b0;
      wcol  <= 1'b0;
      xcnt  <= 2'd0;
      ack_r <= 1'b0;
      dat_r <= 8'h00;
      wrp   <= 2'd0;
      wwp   <= 2'd0;
      wcnt  <= 3'd0;
      rrp   <= 2'd0;
      rwp   <= 2'd0;
      rcnt  <= 3'd0;
      st    <= S_IDLE;
      hcnt  <= 11'd0;
      eidx  <= 4'd0;
      tx_sh <= 8'h00;
      rx_sh <= 8'h00;
      mosi_r <= 1'b0;
      sck_r <= 1'b0;
    end else begin
      // ---------------- Bus interface ----------------
      ack_r <= acc;
      if (acc) dat_r <= rd_val;

      if (acc && we_i && (adr_i == 2'd0))
        spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
      if (acc && we_i && (adr_i == 2'd3))
        sper <= dat_i;

      // ---------------- Status flags ----------------
      if (!spe) begin
        spif <= 1'b0;
        wcol <= 1'b0;
        xcnt <= 2'd0;
      end else begin
        if (acc && we_i && (adr_i == 2'd1)) begin
          if (dat_i[7]) spif <= 1'b0;
          if (dat_i[6]) wcol <= 1'b0;
        end
        if (wcol_set) wcol <= 1'b1;
        if (finish) begin
          if (xcnt == icnt) begin
            spif <= 1'b1;
            xcnt <= 2'd0;
          end else begin
            xcnt <= xcnt + 2'd1;
          end
        end
      end

      // ---------------- FIFO storage ----------------
      if (wpush) begin
        wmem[wwp] <= dat_i;
        wwp <= wwp + 2'd1;
      end
      if (rpush) begin
        rmem[rwp] <= rx_full;
        rwp <= rwp + 2'd1;
      end

      // ---------------- Core ----------------
      if (!spe) begin
        st    <= S_IDLE;
        sck_r <= cpol;
        wrp   <= 2'd0;
        wwp   <= 2'd0;
        wcnt  <= 3'd0;
        rrp   <= 2'd0;
        rwp   <= 2'd0;
        rcnt  <= 3'd0;
      end else begin
        if (wpop) wrp <= wrp + 2'd1;
        if (wpush && !wpop) wcnt <= wcnt + 3'd1;
        else if (!wpush && wpop) wcnt <= wcnt - 3'd1;

        if (rpop) rrp <= rrp + 2'd1;
        if (rpush && !rpop) rcnt <= rcnt + 3'd1;
        else if (!rpush && rpop) rcnt <= rcnt - 3'd1;

        case (st)
          S_IDLE: begin
            sck_r <= cpol;
            if (start) begin
              st     <= S_RUN;
              hcnt   <= hm1;
              eidx   <= 4'd0;
              tx_sh  <= {whead[6:0], 1'b0};
              mosi_r <= whead[7];
            end
          end

          S_RUN: begin
            if (hcnt == 11'd0) begin
              sck_r <= ~sck_r;
              eidx  <= eidx + 4'd1;
              hcnt  <= hm1;
              if (eidx == 4'd15) st <= S_IDLE;

              // Receive: sample on trailing edges
              if (!leading) rx_sh <= rx_full[7:0];

              // Transmit
              if (cpha == 1'b0) begin
                if (!leading) begin
                  mosi_r <= tx_sh[7];
                  tx_sh  <= {tx_sh[6:0], 1'b0};
                end
              end else begin
                if (leading && (eidx != 4'd0)) begin
                  mosi_r <= tx_sh[7];
                  tx_sh  <= {tx_sh[6:0], 1'b0};
                end
              end
            end else begin
              hcnt <= hcnt - 11'd1;
            end
          end

          default: st <= S_IDLE;
        endcase
      end
    end
  end

endmodule
