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

  typedef enum logic {S_IDLE = 1'b0, S_XFER = 1'b1} state_t;
  state_t state;

  logic [7:0]  spcr, sper;
  logic        spif, wcol;
  logic        ack_q;
  logic [7:0]  dat_q;
  logic [7:0]  wmem [0:3];
  logic [7:0]  rmem [0:3];
  logic [1:0]  wtail, whead, rtail, rhead;
  logic [2:0]  wcnt, rcnt;
  logic [3:0]  bitk;
  logic [11:0] hcnt;
  logic        sck_r, mosi_r;
  logic [7:0]  txsh, rxsh;
  logic [1:0]  xcnt;
  logic [7:0]  rd;
  logic [11:0] hm1;

  logic acc, wr_dat, wpush, wcol_set, wpop, rpop, rpush;
  logic spe, cpol, cpha, wfull, wempty, rfull, rempty;
  logic last, samp, upd;
  logic [7:0] rx_full;
  logic [3:0] rate;
  logic [1:0] icnt;

  assign acc      = cyc_i & stb_i & ~ack_q;
  assign spe      = spcr[6];
  assign cpol     = spcr[3];
  assign cpha     = spcr[2];
  assign rate     = {sper[1:0], spcr[1:0]};
  assign icnt     = sper[7:6];

  assign wfull    = (wcnt == 3'd4);
  assign wempty   = (wcnt == 3'd0);
  assign rfull    = (rcnt == 3'd4);
  assign rempty   = (rcnt == 3'd0);

  assign wr_dat   = acc & we_i & (adr_i == 2'd2);
  assign wpush    = wr_dat & spe & ~wfull;
  assign wcol_set = wr_dat & spe & wfull;
  assign rpop     = acc & ~we_i & (adr_i == 2'd2) & ~rempty & spe;
  assign wpop     = (state == S_IDLE) & ~wempty & spe;
  assign last     = (bitk == 4'd15);
  assign rpush    = (state == S_XFER) & (hcnt == hm1) & last;
  assign samp     = cpha ? bitk[0] : ~bitk[0];
  assign upd      = cpha ? ~bitk[0] : bitk[0];
  assign rx_full  = cpha ? {rxsh[6:0], miso_i} : rxsh;

  assign ack_o    = ack_q;
  assign dat_o    = dat_q;
  assign sck_o    = sck_r;
  assign mosi_o   = mosi_r;
  assign inta_o   = spif & spcr[7];

  // half period minus one, in clk cycles
  always_comb begin
    case (rate)
      4'd0:    hm1 = 12'd0;
      4'd1:    hm1 = 12'd1;
      4'd2:    hm1 = 12'd3;
      4'd3:    hm1 = 12'd15;
      4'd4:    hm1 = 12'd31;
      4'd5:    hm1 = 12'd7;
      4'd6:    hm1 = 12'd63;
      4'd7:    hm1 = 12'd127;
      4'd8:    hm1 = 12'd255;
      4'd9:    hm1 = 12'd511;
      4'd10:   hm1 = 12'd1023;
      4'd11:   hm1 = 12'd2047;
      default: hm1 = 12'd0;
    endcase
  end

  // read multiplexer
  always_comb begin
    case (adr_i)
      2'd0:    rd = spcr;
      2'd1:    rd = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
      2'd2:    rd = rmem[rhead];
      2'd3:    rd = sper;
      default: rd = 8'h00;
    endcase
  end

  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr   <= 8'h10;
      sper   <= 8'h00;
      spif   <= 1'b0;
      wcol   <= 1'b0;
      ack_q  <= 1'b0;
      dat_q  <= 8'h00;
      wtail  <= 2'd0;
      whead  <= 2'd0;
      rtail  <= 2'd0;
      rhead  <= 2'd0;
      wcnt   <= 3'd0;
      rcnt   <= 3'd0;
      state  <= S_IDLE;
      bitk   <= 4'd0;
      hcnt   <= 12'd0;
      sck_r  <= 1'b0;
      mosi_r <= 1'b0;
      txsh   <= 8'h00;
      rxsh   <= 8'h00;
      xcnt   <= 2'd0;
    end else begin
      ack_q <= acc;
      if (acc && !we_i) dat_q <= rd;

      // register writes
      if (acc && we_i) begin
        case (adr_i)
          2'd0: spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
          2'd1: begin
            if (dat_i[7]) spif <= 1'b0;
            if (dat_i[6]) wcol <= 1'b0;
          end
          2'd3: sper <= dat_i;
          default: ;
        endcase
      end

      if (!spe) begin
        spif   <= 1'b0;
        wcol   <= 1'b0;
        wtail  <= 2'd0;
        whead  <= 2'd0;
        wcnt   <= 3'd0;
        rtail  <= 2'd0;
        rhead  <= 2'd0;
        rcnt   <= 3'd0;
        state  <= S_IDLE;
        sck_r  <= 1'b0;
        xcnt   <= 2'd0;
        bitk   <= 4'd0;
        hcnt   <= 12'd0;
      end else begin
        if (wcol_set) wcol <= 1'b1;

        if (wpush) begin
          wmem[wtail] <= dat_i;
          wtail <= wtail + 2'd1;
        end
        if (wpush && !wpop)      wcnt <= wcnt + 3'd1;
        else if (wpop && !wpush) wcnt <= wcnt - 3'd1;
        if (wpop) whead <= whead + 2'd1;

        if (rpush) begin
          rmem[rtail] <= rx_full;
          rtail <= rtail + 2'd1;
        end
        if (rpop) rhead <= rhead + 2'd1;
        if (rpush && !rpop)      rcnt <= rcnt + 3'd1;
        else if (rpop && !rpush) rcnt <= rcnt - 3'd1;

        case (state)
          S_IDLE: begin
            sck_r <= cpol;
            if (wpop) begin
              state <= S_XFER;
              bitk  <= 4'd0;
              hcnt  <= 12'd0;
              if (cpha) begin
                txsh <= wmem[whead];
              end else begin
                mosi_r <= wmem[whead][7];
                txsh   <= {wmem[whead][6:0], 1'b0};
              end
            end
          end

          S_XFER: begin
            if (hcnt == hm1) begin
              hcnt <= 12'd0;
              sck_r <= ~sck_r;
              bitk  <= bitk + 4'd1;
              if (samp) rxsh <= {rxsh[6:0], miso_i};
              if (upd) begin
                mosi_r <= txsh[7];
                txsh   <= {txsh[6:0], 1'b0};
              end
              if (last) begin
                state <= S_IDLE;
                if (xcnt == icnt) begin
                  xcnt <= 2'd0;
                  spif <= 1'b1;
                end else begin
                  xcnt <= xcnt + 2'd1;
                end
              end
            end else begin
              hcnt <= hcnt + 12'd1;
            end
          end

          default: state <= S_IDLE;
        endcase
      end
    end
  end

endmodule
