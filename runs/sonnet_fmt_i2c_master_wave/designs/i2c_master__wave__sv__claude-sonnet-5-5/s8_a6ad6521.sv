module i2c_master (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       cyc_i,   // bus cycle valid
    input  logic       stb_i,   // bus strobe
    input  logic       we_i,    // 1 = write, 0 = read
    input  logic [2:0] adr_i,   // register address
    input  logic [7:0] dat_i,   // write data
    output logic [7:0] dat_o,   // read data
    output logic       ack_o,   // bus acknowledge
    output logic       inta_o,  // interrupt request
    input  logic       scl_i,   // I2C clock line as seen on the bus
    output logic       scl_o,   // 0 = this device pulls the clock line low, 1 = released
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o    // 0 = this device pulls the data line low, 1 = released
);

  typedef enum logic [3:0] {
    IDLE, DISP, R1, R2, ST, S1, S2, S2W, S3, K0, K1, K2
  } state_t;

  state_t state;

  logic [15:0] prer, cnt;
  logic [7:0]  ctr, txr, rxr, tx_sr, rx_sr;
  logic        c_sta, c_wr, c_rd, c_sto, c_ack;
  logic [3:0]  bitn;
  logic        if_r, tip, al_r, busy, rxack;
  logic        scl_q, sda_q;

  logic        access, wr_acc, rd_acc, en, done;
  logic        start_det, stop_det;
  logic        b_val, chk, al_stop, al_arb, do_al;
  logic        cr_cmd;
  logic [7:0]  sr;
  logic [7:0]  rdata;

  assign access = cyc_i & stb_i & ~ack_o;
  assign wr_acc = access & we_i;
  assign rd_acc = access & ~we_i;
  assign en     = ctr[7];
  assign done   = (cnt == 16'd0);

  assign start_det = scl_i & scl_q & sda_q & ~sda_i;
  assign stop_det  = scl_i & scl_q & ~sda_q & sda_i;

  assign b_val = c_wr ? ((bitn == 4'd8) ? 1'b1 : tx_sr[7])
                      : ((bitn == 4'd8) ? c_ack : 1'b1);
  assign chk   = sda_o & ((c_wr & (bitn < 4'd8)) | (c_rd & (bitn == 4'd8)));

  assign al_stop = stop_det & (state != IDLE) & (state != K2);
  assign al_arb  = (state == S3) & scl_i & chk & ~sda_i;
  assign do_al   = al_stop | al_arb;

  assign cr_cmd = wr_acc & (adr_i == 3'd4) & (dat_i[4] | dat_i[5] | dat_i[6]);

  assign sr = {rxack, busy, al_r, 3'b000, tip, if_r};

  always_comb begin
    case (adr_i)
      3'd0:    rdata = prer[7:0];
      3'd1:    rdata = prer[15:8];
      3'd2:    rdata = ctr;
      3'd3:    rdata = rxr;
      3'd4:    rdata = sr;
      default: rdata = 8'h00;
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      state  <= IDLE;
      prer   <= 16'hFFFF;
      cnt    <= 16'hFFFF;
      ctr    <= 8'h00;
      txr    <= 8'h00;
      rxr    <= 8'h00;
      tx_sr  <= 8'h00;
      rx_sr  <= 8'h00;
      c_sta  <= 1'b0;
      c_wr   <= 1'b0;
      c_rd   <= 1'b0;
      c_sto  <= 1'b0;
      c_ack  <= 1'b0;
      bitn   <= 4'd0;
      if_r   <= 1'b0;
      tip    <= 1'b0;
      al_r   <= 1'b0;
      busy   <= 1'b0;
      rxack  <= 1'b0;
      scl_q  <= 1'b1;
      sda_q  <= 1'b1;
      scl_o  <= 1'b1;
      sda_o  <= 1'b1;
      ack_o  <= 1'b0;
      inta_o <= 1'b0;
      dat_o  <= 8'h00;
    end else begin
      scl_q  <= scl_i;
      sda_q  <= sda_i;
      ack_o  <= cyc_i & stb_i & ~ack_o;
      inta_o <= if_r & ctr[6];

      if (start_det)     busy <= 1'b1;
      else if (stop_det) busy <= 1'b0;

      // register accesses
      if (wr_acc) begin
        case (adr_i)
          3'd0: prer[7:0]  <= dat_i;
          3'd1: prer[15:8] <= dat_i;
          3'd2: ctr        <= {dat_i[7:6], 6'b000000};
          3'd3: txr        <= dat_i;
          3'd4: begin
            if (dat_i[0]) if_r <= 1'b0;
          end
          default: ;
        endcase
      end
      if (rd_acc) dat_o <= rdata;

      // core state machine
      case (state)
        IDLE: begin
          cnt <= prer;
          if (!en) begin
            scl_o <= 1'b1;
            sda_o <= 1'b1;
          end else if (cr_cmd) begin
            c_sta <= dat_i[7];
            c_sto <= dat_i[6];
            c_rd  <= dat_i[5];
            c_wr  <= dat_i[4];
            c_ack <= dat_i[3];
            tx_sr <= txr;
            bitn  <= 4'd0;
            tip   <= dat_i[5] | dat_i[4];
            if (dat_i[7]) al_r <= 1'b0;
            state <= DISP;
          end
        end

        DISP: begin
          cnt <= prer;
          if (c_sta) begin
            if (!scl_o) begin
              sda_o <= 1'b1;
              state <= R1;
            end else begin
              state <= R2;
            end
          end else if (c_rd | c_wr) begin
            if (!scl_o) begin
              sda_o <= b_val;
              state <= S2;
            end else begin
              scl_o <= 1'b0;
              state <= S1;
            end
          end else begin
            if (!scl_o) begin
              sda_o <= 1'b0;
              state <= K1;
            end else begin
              scl_o <= 1'b0;
              state <= K0;
            end
          end
        end

        R1: begin
          if (done) begin
            scl_o <= 1'b1;
            state <= R2;
            cnt   <= prer;
          end else cnt <= cnt - 16'd1;
        end

        R2: begin
          if (!scl_i) cnt <= prer;
          else if (done) begin
            sda_o <= 1'b0;
            state <= ST;
            cnt   <= prer;
          end else cnt <= cnt - 16'd1;
        end

        ST: begin
          if (done) begin
            scl_o <= 1'b0;
            state <= S1;
            bitn  <= 4'd0;
            cnt   <= prer;
          end else cnt <= cnt - 16'd1;
        end

        S1: begin
          if (done) begin
            sda_o <= b_val;
            state <= S2;
            cnt   <= prer;
          end else cnt <= cnt - 16'd1;
        end

        S2: begin
          if (done) begin
            state <= S2W;
            cnt   <= prer;
          end else cnt <= cnt - 16'd1;
        end

        S2W: begin
          if (done) begin
            scl_o <= 1'b1;
            state <= S3;
            cnt   <= prer;
          end else cnt <= cnt - 16'd1;
        end

        S3: begin
          if (!scl_i) cnt <= prer;
          else if (done) begin
            if (c_rd && (bitn < 4'd8)) rx_sr <= {rx_sr[6:0], sda_i};
            if (c_wr && (bitn == 4'd8)) rxack <= sda_i;
            tx_sr <= {tx_sr[6:0], 1'b0};
            scl_o <= 1'b0;
            cnt   <= prer;
            if (bitn == 4'd8) begin
              if (c_sto) state <= K0;
              else begin
                state <= IDLE;
                tip   <= 1'b0;
                if_r  <= 1'b1;
                if (c_rd) rxr <= rx_sr;
              end
            end else begin
              bitn  <= bitn + 4'd1;
              state <= S1;
            end
          end else cnt <= cnt - 16'd1;
        end

        K0: begin
          if (done) begin
            sda_o <= 1'b0;
            state <= K1;
            cnt   <= prer;
          end else cnt <= cnt - 16'd1;
        end

        K1: begin
          if (done) begin
            scl_o <= 1'b1;
            state <= K2;
            cnt   <= prer;
          end else cnt <= cnt - 16'd1;
        end

        K2: begin
          if (!scl_i) cnt <= prer;
          else if (done) begin
            sda_o <= 1'b1;
            state <= IDLE;
            tip   <= 1'b0;
            if_r  <= 1'b1;
            cnt   <= prer;
            if (c_rd) rxr <= rx_sr;
          end else cnt <= cnt - 16'd1;
        end

        default: state <= IDLE;
      endcase

      // arbitration lost overrides everything
      if (do_al) begin
        scl_o <= 1'b1;
        sda_o <= 1'b1;
        state <= IDLE;
        tip   <= 1'b0;
        al_r  <= 1'b1;
        if_r  <= 1'b1;
        cnt   <= prer;
      end
    end
  end

endmodule
