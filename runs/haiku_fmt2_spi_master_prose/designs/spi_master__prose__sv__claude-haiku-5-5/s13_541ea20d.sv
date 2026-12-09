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

  typedef enum logic [1:0] {S_IDLE = 2'd0, S_ACT = 2'd1, S_GAP = 2'd2} state_t;

  // Half-period in clk cycles for a rate code {ESPR, SPR}
  function automatic logic [11:0] half_period(input logic [3:0] c);
    case (c)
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
      default: half_period = 12'd1;
    endcase
  endfunction

  logic [7:0]  spcr, sper;
  logic        ack_q;
  logic [7:0]  dat_q;
  logic        spif, wcol;
  logic [1:0]  tcnt;
  logic [7:0]  wmem [0:3];
  logic [7:0]  rmem [0:3];
  logic [1:0]  wwp, wrp, rwp, rrp;
  logic [2:0]  wcnt, rcnt;
  state_t      state;
  logic [3:0]  ec;
  logic [11:0] cnt;
  logic [7:0]  txs, rxs;
  logic        pend;
  logic        sck, mosi;

  logic        acc, we_acc, spe, spe_nxt, cpol, cpha;
  logic [11:0] hlf;
  logic [7:0]  rx_byte;
  logic        wpush, wpop, rpush, rpop, wcol_set, xfer_done, spsr_wr;

  assign acc       = cyc_i & stb_i & ~ack_q;
  assign we_acc    = acc & we_i;
  assign spe       = spcr[6];
  assign cpol      = spcr[3];
  assign cpha      = spcr[2];
  assign hlf       = half_period({sper[1:0], spcr[1:0]});
  assign spe_nxt   = (we_acc && (adr_i == 2'd0)) ? dat_i[6] : spe;
  assign rx_byte   = {rxs[6:0], miso_i};
  assign wpush     = we_acc && (adr_i == 2'd2) && spe && (wcnt != 3'd4);
  assign wcol_set  = we_acc && (adr_i == 2'd2) && spe && (wcnt == 3'd4);
  assign wpop      = spe && (wcnt != 3'd0) &&
                     ((state == S_IDLE) || (state == S_GAP && !pend && cnt != 12'd0));
  assign rpop      = acc && !we_i && (adr_i == 2'd2) && (rcnt != 3'd0);
  assign xfer_done = (state == S_ACT) && (cnt == 12'd0) && (ec == 4'd15);
  assign rpush     = xfer_done;
  assign spsr_wr   = we_acc && (adr_i == 2'd1);

  assign ack_o  = ack_q;
  assign dat_o  = dat_q;
  assign inta_o = spif & spcr[7];
  assign sck_o  = sck;
  assign mosi_o = mosi;

  always_ff @(posedge clk_i or negedge rst_i) begin
    if (!rst_i) begin
      spcr    <= 8'h10;
      sper    <= 8'h00;
      ack_q   <= 1'b0;
      dat_q   <= 8'h00;
      spif    <= 1'b0;
      wcol    <= 1'b0;
      tcnt    <= 2'd0;
      wwp     <= 2'd0;
      wrp     <= 2'd0;
      rwp     <= 2'd0;
      rrp     <= 2'd0;
      wcnt    <= 3'd0;
      rcnt    <= 3'd0;
      state   <= S_IDLE;
      ec      <= 4'd0;
      cnt     <= 12'd0;
      txs     <= 8'h00;
      rxs     <= 8'h00;
      pend    <= 1'b0;
      sck     <= 1'b0;
      mosi    <= 1'b0;
    end else begin
      ack_q <= acc;

      // read data
      if (acc) begin
        case (adr_i)
          2'd0: dat_q <= {spcr[7:5], 1'b1, spcr[3:0]};
          2'd1: dat_q <= {spif, wcol, 2'b00, (wcnt == 3'd4), (wcnt == 3'd0),
                          (rcnt == 3'd4), (rcnt == 3'd0)};
          2'd2: dat_q <= rmem[rrp];
          2'd3: dat_q <= sper;
          default: dat_q <= 8'h00;
        endcase
      end

      // control register writes (also applies while disabled)
      if (we_acc) begin
        case (adr_i)
          2'd0: spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
          2'd3: sper <= dat_i;
          default: ;
        endcase
      end

      if (!spe_nxt) begin
        // core disabled: clear FIFOs, flags, counters, transfer
        wwp   <= 2'd0;
        wrp   <= 2'd0;
        wcnt  <= 3'd0;
        rwp   <= 2'd0;
        rrp   <= 2'd0;
        rcnt  <= 3'd0;
        spif  <= 1'b0;
        wcol  <= 1'b0;
        tcnt  <= 2'd0;
        state <= S_IDLE;
        pend  <= 1'b0;
        sck   <= 1'b0;
        cnt   <= 12'd0;
        ec    <= 4'd0;
      end else begin
        // write FIFO
        if (wpush) begin
          wmem[wwp] <= dat_i;
          wwp <= wwp + 2'd1;
        end
        if (wpop) wrp <= wrp + 2'd1;
        if (wpush && !wpop)      wcnt <= wcnt + 3'd1;
        else if (wpop && !wpush) wcnt <= wcnt - 3'd1;

        // read FIFO
        if (rpush) begin
          rmem[rwp] <= rx_byte;
          rwp <= rwp + 2'd1;
        end
        if (rpop) rrp <= rrp + 2'd1;
        if (rpush && !rpop)      rcnt <= rcnt + 3'd1;
        else if (rpop && !rpush) rcnt <= rcnt - 3'd1;

        // flags
        if (wcol_set) wcol <= 1'b1;
        else if (spsr_wr && dat_i[6]) wcol <= 1'b0;

        if (xfer_done && (tcnt == sper[7:6])) spif <= 1'b1;
        else if (spsr_wr && dat_i[7]) spif <= 1'b0;

        if (xfer_done) tcnt <= (tcnt == sper[7:6]) ? 2'd0 : (tcnt + 2'd1);

        // transfer engine
        case (state)
          S_IDLE: begin
            sck <= spe & cpol;
            if (wpop) begin
              txs   <= wmem[wrp];
              mosi  <= wmem[wrp][7];
              pend  <= 1'b1;
              cnt   <= hlf - 12'd1;
              state <= S_GAP;
            end
          end

          S_ACT: begin
            if (cnt != 12'd0) begin
              cnt <= cnt - 12'd1;
            end else begin
              cnt <= hlf - 12'd1;
              sck <= ~sck;
              ec  <= ec + 4'd1;
              if (!ec[0]) begin
                // leading edge
                if (cpha) mosi <= txs[7];
              end else begin
                // trailing edge: sample miso, shift out
                rxs <= rx_byte;
                txs <= txs << 1;
                if (!cpha) mosi <= txs[6];
                if (ec == 4'd15) state <= S_GAP;
              end
            end
          end

          S_GAP: begin
            if (wpop) begin
              txs  <= wmem[wrp];
              mosi <= wmem[wrp][7];
              pend <= 1'b1;
            end
            if (cnt != 12'd0) begin
              cnt <= cnt - 12'd1;
            end else begin
              if (pend) begin
                sck   <= ~cpol;
                cnt   <= hlf - 12'd1;
                ec    <= 4'd1;
                pend  <= 1'b0;
                state <= S_ACT;
              end else begin
                state <= S_IDLE;
              end
            end
          end

          default: state <= S_IDLE;
        endcase
      end
    end
  end

endmodule
