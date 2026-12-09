module spi_fifo4 (
    input  logic       clk,
    input  logic       rst_n,
    input  logic       clr,
    input  logic       push,
    input  logic [7:0] din,
    input  logic       pop,
    output logic [7:0] dout,
    output logic       full,
    output logic       empty
);
    logic [7:0] mem [0:3];
    logic [1:0] wp, rp;
    logic [2:0] cnt;
    logic       do_push, do_pop;

    assign full    = (cnt == 3'd4);
    assign empty   = (cnt == 3'd0);
    assign dout    = mem[rp];
    assign do_push = push && !full;
    assign do_pop  = pop && !empty;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wp  <= 2'd0;
            rp  <= 2'd0;
            cnt <= 3'd0;
        end else if (clr) begin
            wp  <= 2'd0;
            rp  <= 2'd0;
            cnt <= 3'd0;
        end else begin
            if (do_push) begin
                mem[wp] <= din;
                wp      <= wp + 2'd1;
            end
            if (do_pop) rp <= rp + 2'd1;
            case ({do_push, do_pop})
                2'b10:   cnt <= cnt + 3'd1;
                2'b01:   cnt <= cnt - 3'd1;
                default: cnt <= cnt;
            endcase
        end
    end
endmodule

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
    typedef enum logic [1:0] {S_IDLE, S_RUN, S_FIN} state_t;

    state_t     state;
    logic [7:0] spcr, sper;
    logic       spif, wcol;
    logic [7:0] tx, rx;
    logic [3:0] ec;
    logic [10:0] cnt;
    logic [1:0] tc;

    logic spe, spie, cpol, cpha;
    logic [3:0] rate;
    logic [10:0] half;
    logic access;
    logic wfull, wempty, rfull, rempty;
    logic [7:0] wdout, rdout;
    logic wpush, wpop, rpush, rpop;
    logic tick;

    assign spe  = spcr[6];
    assign spie = spcr[7];
    assign cpol = spcr[3];
    assign cpha = spcr[2];
    assign rate = {sper[1:0], spcr[1:0]};

    always_comb begin
        case (rate)
            4'd0:    half = 11'd1;
            4'd1:    half = 11'd2;
            4'd2:    half = 11'd4;
            4'd3:    half = 11'd16;
            4'd4:    half = 11'd32;
            4'd5:    half = 11'd8;
            4'd6:    half = 11'd64;
            4'd7:    half = 11'd128;
            4'd8:    half = 11'd256;
            4'd9:    half = 11'd512;
            4'd10:   half = 11'd1024;
            4'd11:   half = 11'd2048;
            default: half = 11'd1;
        endcase
    end

    assign access = cyc_i & stb_i & ~ack_o;
    assign inta_o = spif & spie;

    assign wpush = access & we_i & (adr_i == 2'd2) & spe;
    assign wpop  = spe & (state == S_IDLE) & ~wempty;
    assign rpush = spe & (state == S_FIN);
    assign rpop  = access & ~we_i & (adr_i == 2'd2);
    assign tick  = (state == S_RUN) && (cnt == (half - 11'd1));

    spi_fifo4 u_wf (
        .clk(clk_i), .rst_n(rst_i), .clr(~spe),
        .push(wpush), .din(dat_i), .pop(wpop),
        .dout(wdout), .full(wfull), .empty(wempty)
    );

    spi_fifo4 u_rf (
        .clk(clk_i), .rst_n(rst_i), .clr(~spe),
        .push(rpush), .din(rx), .pop(rpop),
        .dout(rdout), .full(rfull), .empty(rempty)
    );

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr   <= 8'h10;
            sper   <= 8'h00;
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
            spif   <= 1'b0;
            wcol   <= 1'b0;
            state  <= S_IDLE;
            sck_o  <= 1'b0;
            mosi_o <= 1'b0;
            tx     <= 8'h00;
            rx     <= 8'h00;
            ec     <= 4'd0;
            cnt    <= 11'd0;
            tc     <= 2'd0;
        end else begin
            ack_o <= access;

            // bus access
            if (access) begin
                if (we_i) begin
                    case (adr_i)
                        2'd0: spcr <= dat_i;
                        2'd3: sper <= dat_i;
                        2'd1: begin
                            if (dat_i[7]) spif <= 1'b0;
                            if (dat_i[6]) wcol <= 1'b0;
                        end
                        2'd2: begin
                            if (spe && wfull) wcol <= 1'b1;
                        end
                        default: ;
                    endcase
                end else begin
                    case (adr_i)
                        2'd0: dat_o <= {spcr[7:5], 1'b1, spcr[3:0]};
                        2'd1: dat_o <= {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
                        2'd2: dat_o <= rdout;
                        2'd3: dat_o <= sper;
                        default: dat_o <= 8'h00;
                    endcase
                end
            end

            if (!spe) begin
                state <= S_IDLE;
                sck_o <= 1'b0;
                spif  <= 1'b0;
                wcol  <= 1'b0;
                tc    <= 2'd0;
                ec    <= 4'd0;
                cnt   <= 11'd0;
            end else begin
                case (state)
                    S_IDLE: begin
                        sck_o <= cpol;
                        cnt   <= 11'd0;
                        ec    <= 4'd0;
                        if (wpop) begin
                            if (cpha) begin
                                tx <= wdout;
                            end else begin
                                mosi_o <= wdout[7];
                                tx     <= {wdout[6:0], 1'b0};
                            end
                            state <= S_RUN;
                        end
                    end
                    S_RUN: begin
                        if (tick) begin
                            cnt   <= 11'd0;
                            sck_o <= ~sck_o;
                            ec    <= ec + 4'd1;
                            if (cpha ? ec[0] : ~ec[0])
                                rx <= {rx[6:0], miso_i};
                            if (cpha ? ~ec[0] : ec[0]) begin
                                mosi_o <= tx[7];
                                tx     <= {tx[6:0], 1'b0};
                            end
                            if (ec == 4'd15) state <= S_FIN;
                        end else begin
                            cnt <= cnt + 11'd1;
                        end
                    end
                    S_FIN: begin
                        state <= S_IDLE;
                        if (tc == sper[7:6]) begin
                            tc   <= 2'd0;
                            spif <= 1'b1;
                        end else begin
                            tc <= tc + 2'd1;
                        end
                    end
                    default: state <= S_IDLE;
                endcase
            end
        end
    end
endmodule
