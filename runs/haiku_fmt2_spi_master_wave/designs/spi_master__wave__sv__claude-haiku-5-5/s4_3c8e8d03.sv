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

  typedef enum logic [0:0] {S_IDLE = 1'b0, S_BUSY = 1'b1} state_t;

  // registers
  logic [7:0]  spcr_q, sper_q;
  logic        spif_q, wcol_q, ack_q, inta_q, sck_q, mosi_q;
  logic [7:0]  dat_q;
  state_t      st_q;
  logic [7:0]  txsr_q, rxsr_q;
  logic [3:0]  edg_q;
  logic [11:0] cnt_q;
  logic [11:0] hp;
  logic [1:0]  bcnt_q;

  // FIFOs
  logic [7:0] wmem_q [4];
  logic [7:0] rmem_q [4];
  logic [1:0] wrp_q, wwp_q, rrp_q, rwp_q;
  logic [2:0] wcnt_q, rcnt_q;

  // control
  logic acc, spe, cpha, cpol, icnt_dummy;
  logic wr_spdr, wpush, wcol_set, rd_spdr, rpop, rpush;
  logic start, edge_tick, finish, sample_ev, shift_ev;
  logic [7:0] rx_next, wbyte, rhead;
  logic wfull, wempty, rfull, rempty;
  logic [1:0] icnt;

  assign acc     = cyc_i & stb_i & ~ack_q;
  assign spe     = spcr_q[6];
  assign cpha    = spcr_q[2];
  assign cpol    = spcr_q[3];
  assign icnt    = sper_q[7:6];
  assign icnt_dummy = 1'b0;

  assign wfull   = (wcnt_q == 3'd4);
  assign wempty  = (wcnt_q == 3'd0);
  assign rfull   = (rcnt_q == 3'd4);
  assign rempty  = (rcnt_q == 3'd0);

  assign wbyte   = wmem_q[wrp_q];
  assign rhead   = rmem_q[rrp_q];

  assign wr_spdr  = acc & we_i & (adr_i == 2'd2) & spe;
  assign wpush    = wr_spdr & ~wfull;
  assign wcol_set = wr_spdr & wfull;
  assign rd_spdr  = acc & ~we_i & (adr_i == 2'd2) & ~rempty;
  assign rpop     = rd_spdr;

  assign start      = (st_q == S_IDLE) & spe & ~wempty;
  assign edge_tick  = (st_q == S_BUSY) & (cnt_q == 12'd0);
  assign finish     = edge_tick & (edg_q == 4'd15) & spe;
  assign rpush      = finish & ~rfull;
  assign sample_ev  = cpha ? edg_q[0] : ~edg_q[0];
  assign shift_ev   = cpha ? ~edg_q[0] : edg_q[0];
  assign rx_next    = sample_ev ? {rxsr_q[6:0], miso_i} : rxsr_q;

  // half period in clk cycles from rate code {ESPR, SPR}
  always_comb begin
    case ({sper_q[1:0], spcr_q[1:0]})
      4'b0000: hp = 12'd1;
      4'b0001: hp = 12'd2;
      4'b0010: hp = 12'd4;
      4'b0011: hp = 12'd16;
      4'b0100: hp = 12'd32;
      4'b0101: hp = 12'd8;
      4'b0110: hp = 12'd64;
      4'b0111: hp = 12'd128;
      4'b1000: hp = 12'd256;
      4'b1001: hp = 12'd512;
      4'b1010: hp = 12'd1024;
      4'b1011: hp = 12'd2048;
      default: hp = 12'd1;
    endcase
  end

  assign ack_o  = ack_q;
  assign dat_o  = dat_q;
  assign inta_o = inta_q;
  assign sck_o  = sck_q;
  assign mosi_o = mosi_q;

  // FIFO memories (no reset needed)
  always_ff @(posedge clk_i) begin
    if (wpush) wmem_q[wwp_q] <= dat_i;
    if (rpush) rmem_q[rwp_q] <= rx_next;
  end

  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr_q  <= 8'h10;
      sper_q  <= 8'h00;
      spif_q  <= 1'b0;
      wcol_q  <= 1'b0;
      ack_q   <= 1'b0;
      inta_q  <= 1'b0;
      dat_q   <= 8'h00;
      sck_q   <= 1'b0;
      mosi_q  <= 1'b0;
      st_q    <= S_IDLE;
      txsr_q  <= 8'h00;
      rxsr_q  <= 8'h00;
      edg_q   <= 4'd0;
      cnt_q   <= 12'd0;
      bcnt_q  <= 2'd0;
      wrp_q   <= 2'd0;
      wwp_q   <= 2'd0;
      rrp_q   <= 2'd0;
      rwp_q   <= 2'd0;
      wcnt_q  <= 3'd0;
      rcnt_q  <= 3'd0;
    end else begin
      ack_q  <= acc;
      inta_q <= spif_q & spcr_q[7];

      // register writes
      if (acc && we_i) begin
        case (adr_i)
          2'd0: spcr_q <= {dat_i[7:5], 1'b1, dat_i[3:0]};
          2'd1: begin
            if (dat_i[7]) spif_q <= 1'b0;
            if (dat_i[6]) wcol_q <= 1'b0;
          end
          2'd3: sper_q <= dat_i;
          default: ;
        endcase
      end

      // register reads
      if (acc && !we_i) begin
        case (adr_i)
          2'd0: dat_q <= spcr_q;
          2'd1: dat_q <= {spif_q, wcol_q, 2'b00, wfull, wempty, rfull, rempty};
          2'd2: dat_q <= rempty ? 8'h00 : rhead;
          2'd3: dat_q <= sper_q;
          default: dat_q <= 8'h00;
        endcase
      end

      // transfer engine
      if (!spe) begin
        st_q  <= S_IDLE;
        sck_q <= 1'b0;
        edg_q <= 4'd0;
      end else if (st_q == S_IDLE) begin
        sck_q <= cpol;
        if (!wempty) begin
          txsr_q <= wbyte;
          mosi_q <= wbyte[7];
          edg_q  <= 4'd0;
          cnt_q  <= hp - 12'd1;
          st_q   <= S_BUSY;
        end
      end else begin
        if (cnt_q == 12'd0) begin
          cnt_q <= hp - 12'd1;
          sck_q <= ~sck_q;
          edg_q <= edg_q + 4'd1;
          if (sample_ev) rxsr_q <= {rxsr_q[6:0], miso_i};
          if (shift_ev) begin
            txsr_q <= txsr_q << 1;
            mosi_q <= cpha ? txsr_q[7] : txsr_q[6];
          end
          if (finish) st_q <= S_IDLE;
        end else begin
          cnt_q <= cnt_q - 12'd1;
        end
      end

      // status flags and interrupt block counter
      if (!spe) begin
        spif_q <= 1'b0;
        wcol_q <= 1'b0;
        bcnt_q <= 2'd0;
      end else begin
        if (wcol_set) wcol_q <= 1'b1;
        if (finish) begin
          if (bcnt_q == icnt) begin
            spif_q <= 1'b1;
            bcnt_q <= 2'd0;
          end else begin
            bcnt_q <= bcnt_q + 2'd1;
          end
        end
      end

      // write FIFO pointers and count
      if (wpush) wwp_q <= wwp_q + 2'd1;
      if (start) wrp_q <= wrp_q + 2'd1;
      if (wpush && !start)      wcnt_q <= wcnt_q + 3'd1;
      else if (!wpush && start) wcnt_q <= wcnt_q - 3'd1;

      // read FIFO pointers and count
      if (rpush) rwp_q <= rwp_q + 2'd1;
      if (rpop)  rrp_q <= rrp_q + 2'd1;
      if (rpush && !rpop)      rcnt_q <= rcnt_q + 3'd1;
      else if (!rpush && rpop) rcnt_q <= rcnt_q - 3'd1;

      // core disabled: flush FIFOs
      if (!spe) begin
        wcnt_q <= 3'd0;
        rcnt_q <= 3'd0;
        wrp_q  <= 2'd0;
        wwp_q  <= 2'd0;
        rrp_q  <= 2'd0;
        rwp_q  <= 2'd0;
      end
    end
  end

endmodule
