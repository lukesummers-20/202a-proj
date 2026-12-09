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

  logic [7:0]  spcr, sper;
  logic        busy;
  logic [3:0]  e;
  logic [11:0] cnt;
  logic [7:0]  sh, rx;
  logic        spif, wcol;
  logic [1:0]  bcnt;
  logic [7:0]  wmem [0:3];
  logic [1:0]  wwp, wrp;
  logic [2:0]  wcnt;
  logic [7:0]  rmem [0:3];
  logic [1:0]  rwp, rrp;
  logic [2:0]  rcnt;

  logic        spe, cpol, cpha, spie;
  logic        acc, wstart, wpush, rpush, rpop;
  logic [11:0] half_m1;
  logic [3:0]  rate;
  logic [7:0]  rd_val;
  logic [7:0]  rx_push;

  always_comb begin
    spe  = spcr[6];
    cpol = spcr[3];
    cpha = spcr[2];
    spie = spcr[7];

    acc  = cyc_i & stb_i & ~ack_o;
    rate = {sper[1:0], spcr[1:0]};

    case (rate)
      4'd0:    half_m1 = 12'd0;
      4'd1:    half_m1 = 12'd1;
      4'd2:    half_m1 = 12'd3;
      4'd3:    half_m1 = 12'd15;
      4'd4:    half_m1 = 12'd31;
      4'd5:    half_m1 = 12'd7;
      4'd6:    half_m1 = 12'd63;
      4'd7:    half_m1 = 12'd127;
      4'd8:    half_m1 = 12'd255;
      4'd9:    half_m1 = 12'd511;
      4'd10:   half_m1 = 12'd1023;
      4'd11:   half_m1 = 12'd2047;
      default: half_m1 = 12'd0;
    endcase

    wstart = spe & ~busy & (wcnt != 3'd0);
    wpush  = acc & we_i & (adr_i == 2'd2) & spe & (wcnt != 3'd4);
    rpush  = busy & (cnt == 12'd0) & (e == 4'd15);
    rpop   = acc & ~we_i & (adr_i == 2'd2) & (rcnt != 3'd0);
    rx_push = cpha ? {rx[6:0], miso_i} : rx;

    case (adr_i)
      2'd0: rd_val = {spcr[7:5], 1'b1, spcr[3:0]};
      2'd1: rd_val = {spif, wcol, 2'b00, (wcnt == 3'd4), (wcnt == 3'd0),
                      (rcnt == 3'd4), (rcnt == 3'd0)};
      2'd2: rd_val = (rcnt != 3'd0) ? rmem[rrp] : 8'h00;
      default: rd_val = sper;
    endcase
  end

  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr   <= 8'h10;
      sper   <= 8'h00;
      ack_o  <= 1'b0;
      dat_o  <= 8'h00;
      inta_o <= 1'b0;
      sck_o  <= 1'b0;
      mosi_o <= 1'b0;
      busy   <= 1'b0;
      e      <= 4'd0;
      cnt    <= 12'd0;
      sh     <= 8'h00;
      rx     <= 8'h00;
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
      ack_o  <= acc;
      inta_o <= spie & spif;
      if (acc & ~we_i) dat_o <= rd_val;

      // register writes (SPCR and SPER always writable)
      if (acc & we_i) begin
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
        sck_o <= 1'b0;
        busy  <= 1'b0;
        e     <= 4'd0;
        cnt   <= 12'd0;
        spif  <= 1'b0;
        wcol  <= 1'b0;
        bcnt  <= 2'd0;
        wwp   <= 2'd0;
        wrp   <= 2'd0;
        wcnt  <= 3'd0;
        rwp   <= 2'd0;
        rrp   <= 2'd0;
        rcnt  <= 3'd0;
      end else begin
        // write collision
        if (acc & we_i & (adr_i == 2'd2) & (wcnt == 3'd4)) wcol <= 1'b1;

        // write FIFO
        if (wpush) begin
          wmem[wwp] <= dat_i;
          wwp <= wwp + 2'd1;
        end
        if (wstart) wrp <= wrp + 2'd1;
        if (wpush && !wstart)      wcnt <= wcnt + 3'd1;
        else if (!wpush && wstart) wcnt <= wcnt - 3'd1;

        // read FIFO
        if (rpush) begin
          rmem[rwp] <= rx_push;
          rwp <= rwp + 2'd1;
        end
        if (rpop) rrp <= rrp + 2'd1;
        if (rpush && !rpop)      rcnt <= rcnt + 3'd1;
        else if (!rpush && rpop) rcnt <= rcnt - 3'd1;

        // transfer engine
        if (!busy) begin
          sck_o <= cpol;
          if (wstart) begin
            busy   <= 1'b1;
            e      <= 4'd0;
            cnt    <= half_m1;
            sh     <= wmem[wrp];
            mosi_o <= wmem[wrp][7];
          end
        end else if (cnt != 12'd0) begin
          cnt <= cnt - 12'd1;
        end else begin
          cnt   <= half_m1;
          sck_o <= ~sck_o;
          e     <= e + 4'd1;
          if (!e[0]) begin
            // leading edge
            if (!cpha) rx <= {rx[6:0], miso_i};
            else if (e != 4'd0) begin
              sh     <= {sh[6:0], 1'b0};
              mosi_o <= sh[6];
            end
          end else begin
            // trailing edge
            if (cpha) rx <= {rx[6:0], miso_i};
            else if (e != 4'd15) begin
              sh     <= {sh[6:0], 1'b0};
              mosi_o <= sh[6];
            end
          end
          if (e == 4'd15) begin
            busy <= 1'b0;
            if (bcnt == sper[7:6]) begin
              bcnt <= 2'd0;
              spif <= 1'b1;
            end else begin
              bcnt <= bcnt + 2'd1;
            end
          end
        end
      end
    end
  end

endmodule
