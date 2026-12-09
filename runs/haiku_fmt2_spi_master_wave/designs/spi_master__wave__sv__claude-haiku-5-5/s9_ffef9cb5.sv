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

  typedef enum logic [1:0] {IDLE = 2'd0, XFER = 2'd1} state_t;

  typedef struct packed {
    logic       spie;
    logic       spe;
    logic       rsv;
    logic       cpol;
    logic       cpha;
    logic [1:0] spr;
  } spcr_t;

  typedef struct packed {
    logic [1:0] icnt;
    logic [3:0] rsvd;
    logic [1:0] espr;
  } sper_t;

  state_t      st;
  spcr_t       spcr;
  sper_t       sper;

  logic        ack_q;
  logic [7:0]  dat_q;
  logic        spif, wcol;
  logic [1:0]  bcnt;

  logic [7:0]  wmem [0:3];
  logic [1:0]  wwp, wrp;
  logic [2:0]  wcnt;
  logic [7:0]  rmem [0:3];
  logic [1:0]  rwp, rrp;
  logic [2:0]  rcnt;

  logic [11:0] cnt;
  logic [3:0]  k;
  logic [7:0]  tx_sh, rx_sh;
  logic        mosi_q, sck_q;

  // combinational helpers
  logic        acc, wr_spcr, wr_spsr, wr_sper, wr_spdr, rd_spdr;
  logic        spe_n;
  logic [3:0]  code;
  logic [11:0] half;
  logic        start_xfer, tick, last_bit, sample_evt, put_evt, complete;
  logic [7:0]  rx_next, rx_final;
  logic        wpush, wpop, rpush, rpop, wcol_set;
  logic [7:0]  rd_mux;

  always_comb begin
    acc      = cyc_i & stb_i & ~ack_q;
    wr_spcr  = acc & we_i & (adr_i == 2'd0);
    wr_spsr  = acc & we_i & (adr_i == 2'd1);
    wr_sper  = acc & we_i & (adr_i == 2'd3);
    wr_spdr  = acc & we_i & (adr_i == 2'd2) & spcr.spe;
    rd_spdr  = acc & ~we_i & (adr_i == 2'd2);
    spe_n    = wr_spcr ? dat_i[6] : spcr.spe;

    code     = {sper.espr, spcr.spr};
    case (code)
      4'b0000: half = 12'd1;
      4'b0001: half = 12'd2;
      4'b0010: half = 12'd4;
      4'b0011: half = 12'd16;
      4'b0100: half = 12'd32;
      4'b0101: half = 12'd8;
      4'b0110: half = 12'd64;
      4'b0111: half = 12'd128;
      4'b1000: half = 12'd256;
      4'b1001: half = 12'd512;
      4'b1010: half = 12'd1024;
      4'b1011: half = 12'd2048;
      default: half = 12'd1;
    endcase

    start_xfer = (st == IDLE) & spcr.spe & (wcnt != 3'd0);
    tick       = (st == XFER) & (cnt == 12'd0);
    last_bit   = (k == 4'd15);
    sample_evt = spcr.cpha ? k[0] : ~k[0];
    put_evt    = spcr.cpha ? (~k[0] & (k != 4'd0)) : k[0];
    complete   = tick & last_bit;
    rx_next    = {rx_sh[6:0], miso_i};
    rx_final   = spcr.cpha ? rx_next : rx_sh;

    wpush      = wr_spdr & (wcnt != 3'd4);
    wcol_set   = wr_spdr & (wcnt == 3'd4);
    wpop       = start_xfer;
    rpop       = rd_spdr & (rcnt != 3'd0);
    rpush      = complete & (rcnt != 3'd4);

    case (adr_i)
      2'd0: rd_mux = {spcr.spie, spcr.spe, spcr.rsv, 1'b1, spcr.cpol, spcr.cpha, spcr.spr};
      2'd1: rd_mux = {spif, wcol, 2'b00, (wcnt == 3'd4), (wcnt == 3'd0), (rcnt == 3'd4), (rcnt == 3'd0)};
      2'd2: rd_mux = (rcnt != 3'd0) ? rmem[rrp] : 8'h00;
      default: rd_mux = {sper.icnt, sper.rsvd, sper.espr};
    endcase
  end

  // FIFO data storage (no reset needed)
  always_ff @(posedge clk_i) begin
    if (wpush) wmem[wwp] <= dat_i;
    if (rpush) rmem[rwp] <= rx_final;
  end

  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr    <= '0;
      sper    <= '0;
      ack_q   <= 1'b0;
      dat_q   <= 8'h00;
      spif    <= 1'b0;
      wcol    <= 1'b0;
      bcnt    <= 2'd0;
      wwp     <= 2'd0;
      wrp     <= 2'd0;
      wcnt    <= 3'd0;
      rwp     <= 2'd0;
      rrp     <= 2'd0;
      rcnt    <= 3'd0;
      st      <= IDLE;
      cnt     <= 12'd0;
      k       <= 4'd0;
      tx_sh   <= 8'h00;
      rx_sh   <= 8'h00;
      mosi_q  <= 1'b0;
      sck_q   <= 1'b0;
      inta_o  <= 1'b0;
    end else begin
      // bus interface
      ack_q <= acc;
      if (acc) dat_q <= rd_mux;

      if (wr_spcr)
        spcr <= spcr_t'{spie: dat_i[7], spe: dat_i[6], rsv: dat_i[5],
                        cpol: dat_i[3], cpha: dat_i[2], spr: dat_i[1:0]};
      if (wr_sper)
        sper <= sper_t'{icnt: dat_i[7:6], rsvd: dat_i[5:2], espr: dat_i[1:0]};

      inta_o <= spif & spcr.spie;

      if (!spe_n) begin
        // core disabled: clear everything
        st     <= IDLE;
        cnt    <= 12'd0;
        k      <= 4'd0;
        sck_q  <= 1'b0;
        spif   <= 1'b0;
        wcol   <= 1'b0;
        bcnt   <= 2'd0;
        wwp    <= 2'd0;
        wrp    <= 2'd0;
        wcnt   <= 3'd0;
        rwp    <= 2'd0;
        rrp    <= 2'd0;
        rcnt   <= 3'd0;
      end else begin
        // status flags
        if (wr_spsr & dat_i[6]) wcol <= 1'b0;
        if (wcol_set) wcol <= 1'b1;

        if (wr_spsr & dat_i[7]) spif <= 1'b0;
        if (complete) begin
          if (bcnt == sper.icnt) begin
            bcnt <= 2'd0;
            spif <= 1'b1;
          end else begin
            bcnt <= bcnt + 2'd1;
          end
        end

        // FIFO pointers and counts
        if (wpush) wwp <= wwp + 2'd1;
        if (wpop)  wrp <= wrp + 2'd1;
        wcnt <= wcnt + {2'b00, wpush} - {2'b00, wpop};
        if (rpush) rwp <= rwp + 2'd1;
        if (rpop)  rrp <= rrp + 2'd1;
        rcnt <= rcnt + {2'b00, rpush} - {2'b00, rpop};

        // transfer engine
        case (st)
          IDLE: begin
            sck_q <= spcr.cpol;
            if (start_xfer) begin
              st     <= XFER;
              tx_sh  <= wmem[wrp];
              mosi_q <= wmem[wrp][7];
              cnt    <= half - 12'd1;
              k      <= 4'd0;
            end
          end

          XFER: begin
            if (cnt == 12'd0) begin
              cnt   <= half - 12'd1;
              sck_q <= ~sck_q;
              k     <= k + 4'd1;
              if (sample_evt) rx_sh <= rx_next;
              if (put_evt) begin
                tx_sh  <= {tx_sh[6:0], 1'b0};
                mosi_q <= tx_sh[6];
              end
              if (complete) st <= IDLE;
            end else begin
              cnt <= cnt - 12'd1;
            end
          end

          default: st <= IDLE;
        endcase
      end
    end
  end

  assign dat_o  = dat_q;
  assign ack_o  = ack_q;
  assign sck_o  = sck_q;
  assign mosi_o = mosi_q;

endmodule
